import Cocoa; import ChatCore
import ChatPermissions
import Strings
import LoomAppKit; import Colors; import ColorEquality
import Postbox
import TelegramCore
import SwiftSignalKit
import ColorPalette
import InAppSettings
import FoundationUtils
import ChatHistoryModel
import FeatureNavigation
import InputDataUI
import InputTextView
import LoomCore
import LoomUI
import TelegramCallsCore
import TelegramContext
import InlineStickerLayer
import TelegramMediaImages
import TelegramMedia

import ChatModeTypes
import TelegramTheme
import TelegramUtils
import TelegramMediaResources
import InputView
import AppAnalytics

func storiesBundleStickerFile(_ name: String) -> TelegramMediaFile {
    let resource = LocalBundleResource(name: name, ext: "tgs")
    return TelegramMediaFile(fileId: MediaId(namespace: 0, id: MediaId.Id(resource.name.hashValue)), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: nil, attributes: [.Sticker(displayText: "", packReference: nil, maskData: nil), .Animated, .FileName(fileName: "telegram-animoji.tgs")], alternativeRepresentations: [])
}

struct StoryReactionAction {
    let item: UpdateMessageReaction
    let fromRect: CGRect?
}

private let storedTheme = generateTheme(palette: nightAccentPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: .init())

public var darkAppearance: TelegramPresentationTheme {
    theme.colors.isDark ? theme : storedTheme
}

final class StoryRecordingHandle: ValueEquatable {
    let session: any StoryRecordingSession
    init(_ session: any StoryRecordingSession) { self.session = session }
    func isValueEqual(to other: StoryRecordingHandle) -> Bool { self.session === other.session }
}

final class StoryInteraction {
    struct State: Equatable {
        struct StreamCall: ValueEquatable {
            func isValueEqual(to rhs: StoryInteraction.State.StreamCall) -> Bool {
                call?.internalId == rhs.call?.internalId && members == rhs.members && state == rhs.state && messages == rhs.messages
            }

            var call: PresentationGroupCall?
            var members: PresentationGroupCallMembers?
            var state: PresentationGroupCallState?
            var messages: GroupCallMessagesContext.State?
            var test: Bool = false

            var inputEnabled: Bool { state?.messagesEnabled?.isEnabled == true || state?.messagesEnabled?.canChange == true }
            var sendPaidMessagesStars: Int64? {
                test && state?.messagesEnabled?.sendPaidMessagesStars == nil ? 35 : state?.messagesEnabled?.sendPaidMessagesStars
            }
        }

        var inputs: [PeerId: ChatTextInputState] = [:]
        var input: ChatTextInputState { findInput(entryId) }
        func findInput(_ entryId: PeerId?) -> ChatTextInputState { entryId.flatMap { inputs[$0] } ?? ChatTextInputState() }

        var mouseDown: Bool = false
        var longDown: Bool = false
        var inputInFocus: Bool = false
        var hasPopover: Bool = false
        var hasMenu: Bool = false
        var hasModal: Bool = false
        var windowIsKey: Bool = false
        var _inTransition: Bool = false
        var lock: Bool = false
        var hasReactions: Bool = false
        var hasLikePanel: Bool = false
        var isSpacePaused: Bool = false
        var readingText: Bool = false
        var magnified: Bool = false
        var isMuted: Bool = false
        var focusedStoryId: StoryId?
        var storyId: Int32? { focusedStoryId?.id }
        var entryId: PeerId? = nil
        var closed: Bool = false
        var lastHideMessageId: Int64? = nil
        var messageStarPrice: Int64? = nil
        var volume: Float = FastSettings.volumeStoryRate
        var isSeeking = false
        var canRecordVoice: Bool = true
        var emojiState: EntertainmentState = FastSettings.entertainmentState
        var inputRecording: StoryRecordingHandle?
        var recordType: RecordingStateSettings = FastSettings.recordingState
        var stealthMode: Stories.StealthModeState = .init(activeUntilTimestamp: nil, cooldownUntilTimestamp: nil)
        var slowMode: SlowMode?
        var canViewStats: Bool = false
        var reactions: AvailableReactions?
        var mediaCall: StreamCall?
        var myStars: StarsAmount? = nil

        var inputLimits: (length: Int, emojis: Int) {
            guard mediaCall != nil else { return (100000, 100000) }
            guard let messageStarPrice else { return (30, 0) }
            let config = getEffectiveStarConfig(for: messageStarPrice)
            return (config.length, config.emojis)
        }

        var wideInput: Bool {
            let accept = entryId?.namespace == Namespaces.Peer.CloudUser || entryId?.namespace == Namespaces.Peer.CloudChannel
            return (inputInFocus || hasPopover) && accept
        }

        var isPaused: Bool {
            mouseDown || inputInFocus || hasPopover || hasModal || !windowIsKey || inTransition || hasMenu || hasReactions || isSpacePaused || readingText || inputRecording != nil || closed || magnified || longDown || hasLikePanel || isSeeking
        }

        var inTransition: Bool { _inTransition || lock }
    }

    struct Update: Equatable {
        let value: State
        let animated: Bool
    }

    private(set) var presentation: State
    private let presentationPromise: ValuePromise<Update>
    var presentationUpdates: Signal<Update, NoError> {
        presentationPromise.get() |> filter { [weak self] update in self?.presentation == update.value }
    }
    private var replyActionRevision = UUID()

    init(presentation: State = .init(isMuted: FastSettings.storyIsMuted)) {
        self.presentation = presentation
        self.presentationPromise = ValuePromise(.init(value: presentation, animated: false))
    }

    func captureReplyValidity() -> () -> Bool {
        let revision = replyActionRevision
        return { [weak self] in
            guard let self, !self.presentation.closed else { return false }
            return self.replyActionRevision == revision
        }
    }

    func captureReplyAction() -> () -> Bool {
        let isCurrent = captureReplyValidity()
        var consumed = false
        return {
            guard !consumed else { return false }
            consumed = true
            return isCurrent()
        }
    }

    func startRecording(context: any AccountContextProtocol, analyticsContext: AnalyticsContext, autohold: Bool, via: AnalyticsValues.Via? = nil, sendMedia: @escaping ([MediaSenderContainer]) -> Void, sendRecordingMedia: (([MediaSenderContainer], AnalyticsRecordingRequest?) -> Void)? = nil) {
        let isAudio = presentation.recordType == .voice
        let journey = AnalyticsRecordingJourney(context: analyticsContext, kind: isAudio ? .voice : .video, surface: .storyReply, initialMode: autohold ? .locked : .hold, via: via)
        guard let session = StoriesHooks.shared.startStoryRecording(context, analyticsContext, journey, isAudio, autohold, sendMedia, sendRecordingMedia, { [weak self] in
            self?.resetRecording()
        }) else { return }
        update { $0.inputRecording = StoryRecordingHandle(session) }
    }

    func update(animated: Bool = true, _ f: (inout State) -> Void) {
        let oldValue = presentation
        var updated = oldValue
        f(&updated)
        presentation = updated
        if oldValue.entryId != presentation.entryId || oldValue.focusedStoryId != presentation.focusedStoryId || oldValue.closed != presentation.closed || (oldValue.mediaCall != nil) != (presentation.mediaCall != nil) || oldValue.mediaCall?.call?.internalId != presentation.mediaCall?.call?.internalId {
            replyActionRevision = UUID()
        }
        if oldValue != presentation {
            presentationPromise.set(.init(value: presentation, animated: animated))
        }
    }

    private func persistVolume() {
        FastSettings.storyIsMuted = presentation.isMuted
        FastSettings.setStoryVolumeRate(presentation.volume)
    }

    func updateMagnify(_ value: CGFloat) { update { $0.magnified = value != 1.0 } }
    func flushPauses() { update { $0.isSpacePaused = false } }
    func resetRecording() { update { $0.inputRecording = nil } }
    func canBeMuted(_ story: EngineStoryItem) -> Bool { story.media._asMedia() is TelegramMediaFile }
    func hasNoSound(_ story: EngineStoryItem) -> Bool { (story.media._asMedia() as? TelegramMediaFile)?.hasNoSound ?? true }

    func toggleMuted() {
        update {
            $0.isMuted = !$0.isMuted
            $0.volume = $0.isMuted ? 0 : 1
        }
        persistVolume()
    }

    func setVolume(_ volume: Float) {
        update {
            $0.volume = volume
            $0.isMuted = $0.volume == 0
        }
        persistVolume()
    }

    func clearInput() {
        update { current in
            if let entryId = current.entryId { current.inputs[entryId] = ChatTextInputState() }
            current.inputInFocus = false
            current.lastHideMessageId = nil
            current.messageStarPrice = current.mediaCall?.sendPaidMessagesStars
        }
    }

    func appendText(_ text: Updated_ChatTextInputState, selectedRange: Range<Int>? = nil) -> Range<Int> {
        let selectedRange = selectedRange ?? presentation.input.selectionRange
        let updated = presentation.input.textInputState().replacing(selectedRange, with: text)
        update { if let entryId = $0.entryId { $0.inputs[entryId] = updated.textInputState() } }
        return selectedRange.lowerBound ..< updated.selectionRange.lowerBound
    }
}

final class StoryArguments {
    let context: any AccountContextProtocol
    let interaction: StoryInteraction
    let chatSession: any StoryChatSession
    weak var actions: StoryViewerLoomLibrary.Session?

    init(context: any AccountContextProtocol, interaction: StoryInteraction, chatSession: any StoryChatSession, actions: StoryViewerLoomLibrary.Session) {
        self.context = context
        self.interaction = interaction
        self.chatSession = chatSession
        self.actions = actions
    }

    func longDown() { interaction.update { $0.longDown = true } }
    func down() { interaction.update { $0.mouseDown = true } }
    func up() { interaction.update { $0.mouseDown = false; $0.longDown = false } }
    func inputFocus() { interaction.update { $0.inputInFocus = true; $0.isSpacePaused = true; $0.readingText = false } }
    func inputUnfocus() { interaction.update { $0.inputInFocus = false; $0.isSpacePaused = false } }
}

func selectedStoryReactions(_ reaction: MessageReaction.Reaction?) -> [StorySelectedReaction] {
    switch reaction {
    case let .builtin(emoji): return [.builtin(emoji)]
    case let .custom(id): return [.custom(id)]
    case .stars, nil: return []
    }
}

private func showStoryRepost<Context: AccountContextProtocol>(_ story: StoryContentItem, context: Context) {
    guard story.sharable else { return }
    LoomScreens.present("stories.privacy", context: context, native: ["presentation": darkAppearance, "reason": StoryPrivacyReason.share(story)])
}

func storyReactionsWindow(context: any AccountContextProtocol, peerId: PeerId, react: @escaping (StoryReactionAction) -> Void, onClose: @escaping () -> Void, selectedItems: [StorySelectedReaction]) -> Signal<Window?, NoError> {
    storyReactionsValues(context: context, peerId: peerId, react: react, onClose: onClose, name: "reactions", selectedItems: selectedItems) |> map { value in
        guard let (panel, host) = value else { return nil }
        let view = host.view
        panel._canBecomeMain = false
        panel._canBecomeKey = false
        panel.level = .popUpMenu
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.contentView?.addSubview(view)
        panel.contentView?.wantsLayer = true
        view.setFrameOrigin(.zero)
        view.autoresizingMask = [.width, .height]
        return panel
    }
}

private func storyReactions(context: any AccountContextProtocol, peerId: PeerId, react: @escaping (StoryReactionAction) -> Void, onClose: @escaping () -> Void, selectedItems: [StorySelectedReaction] = []) -> Signal<(any StoryReactionsListHost)?, NoError> {
    storyReactionsValues(context: context, peerId: peerId, react: react, onClose: onClose, selectedItems: selectedItems) |> map { $0?.1 }
}

private func storyReactionsValues(context: any AccountContextProtocol, peerId: PeerId, react: @escaping (StoryReactionAction) -> Void, onClose: @escaping () -> Void, name: String = "", selectedItems: [StorySelectedReaction] = []) -> Signal<(Window, any StoryReactionsListHost)?, NoError> {
    let builtin = context.reactions.stateValue
    let reactions: Signal<[RecentReactionItem], NoError> = StoriesHooks.shared.emojiesReactions(context, 100) |> map { view in
        let items = view.orderedItemListsViews
            .last(where: { $0.collectionId == Namespaces.OrderedItemList.CloudTopReactions })?
            .items.compactMap { $0.contents.get(RecentReactionItem.self) } ?? []
        return items.filter { value in
            if context.isPremium { return true }
            if case .custom = value.content { return false }
            return true
        }
    }

    return combineLatest(queue: .mainQueue(), builtin, reactions) |> take(1) |> map { builtin, reactions in
        let enabled = builtin?.enabled ?? []
        let available: [ContextReaction] = reactions.compactMap { value in
            switch value.content {
            case let .builtin(emoji):
                guard let generic = enabled.first(where: { $0.value.string == emoji }) else { return nil }
                return .builtin(value: generic.value, staticFile: generic.staticIcon._parse(), selectFile: generic.selectAnimation._parse(), appearFile: generic.appearAnimation._parse(), isSelected: selectedItems.contains(.builtin(emoji)))
            case let .custom(file):
                let parsed = file._parse()
                return .custom(value: .custom(parsed.fileId.id), fileId: parsed.fileId.id, parsed, isSelected: selectedItems.contains(.custom(parsed.fileId.id)))
            case .stars:
                return nil
            }
        }
        guard !available.isEmpty else { return nil }

        let reveal: ((NSView) -> Void)? = { view in
            StoriesHooks.shared.showStoryReactionsWindow(context, peerId, selectedItems, view, darkAppearance, name, { file, fromRect in
                let value: UpdateMessageReaction = file.stickerText.map { .builtin($0) } ?? .custom(fileId: file.fileId.id, file: file)
                react(.init(item: value, fromRect: fromRect))
                onClose()
            }, onClose)
        }
        return StoriesHooks.shared.makeStoryReactionsList(context, Array(available.prefix(7)), 7, true, darkAppearance, { value, fromRect in
            onClose()
            react(.init(item: value.toUpdate(), fromRect: fromRect))
        }, reveal)
    } |> deliverOnMainQueue
}

enum StoryTooltipSource {
    case reaction(StoryReactionAction)
    case media([Media])
    case text
    case pinned(Peer, Bool)
    case notice(String, argument: String? = nil)
    case privacy(Peer, closeFriends: Bool, contacts: Bool)
    case countdown(String, Int)
    case restricted(String)
    case tooltip(String, String)
}

enum StoryViewerLoomLibrary {
    static func navigationTakesHit(at point: NSPoint, in view: LoomView) -> Bool {
        ["prevButton", "nextButton"].contains { id in
            guard let target = view.element(id: id) else { return false }
            return view.rect(of: target).contains(point)
        }
    }

    private static func present(_ context: any AccountContextProtocol, storyContent: StoryContentContext, peerId: PeerId,
                                initial: StoryInitialIndex?, origin: AnalyticsContext) {
        LoomScreens.present("stories.viewer", context: context, native: [
            "stories": storyContent, "initial": initial as Any, "analytics": origin.restricting(peerId: peerId)
        ], style: .background)
    }

    static func showStories<Context: AccountContextProtocol>(context: Context, isHidden: Bool, initialId: StoryInitialIndex?, singlePeer: Bool, analyticsContext: AnalyticsContext?) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: initialId?.peerId ?? context.peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        let storyContent = StoryContentContextImpl(context: context, isHidden: isHidden, focusedPeerId: initialId?.peerId, singlePeer: singlePeer)

        let signal = origin.preservingPresentation(origin.preservingPresentation(storyContent.state
        |> deliverOn(prepareQueue)
        |> take(1))
        |> mapToSignal { state -> Signal<StoryContentContextState, NoError> in
            if let slice = state.slice {
                let source = origin.restricting(peerId: slice.peer.id)
                let presentation = source.beginPresentation()
                defer { presentation.end() }
                return source.preservingPresentation(waitUntilStoryMediaPreloaded(context: context, peerId: slice.peer.id, storyItem: slice.item.storyItem)
                |> timeout(4.0, queue: .mainQueue(), alternate: .complete())
                |> map { _ -> StoryContentContextState in
                }
                |> then(.single(state)))
            } else {
                return .single(state)
            }
        }
        |> deliverOnMainQueue
        |> map { state in
            guard let slice = state.slice else { return }
            present(context, storyContent: storyContent, peerId: slice.peer.id, initial: initialId, origin: origin)
        }
        |> ignoreValues)

        if let setProgress = initialId?.setProgress {
            setProgress(signal)
        } else {
            _ = signal.start()
        }
    }

    private static func presentWhenReady<Context: AccountContextProtocol>(
        _ context: Context, storyContent: StoryContentContext, origin: AnalyticsContext,
        initial: @escaping (StoryContentContextState.FocusedSlice) -> StoryInitialIndex?
    ) {
        _ = origin.preservingPresentation(storyContent.state |> filter { $0.slice != nil } |> take(1) |> deliverOnMainQueue).start(next: { state in
            guard let slice = state.slice else { return }
            present(context, storyContent: storyContent, peerId: slice.peer.id, initial: initial(slice), origin: origin)
        })
    }

    static func showSingleStory<Context: AccountContextProtocol>(context: Context, storyId: StoryId, initialId: StoryInitialIndex?, readGlobally: Bool, emptyCallback: (() -> Void)?, analyticsContext: AnalyticsContext?, waiting: ((Signal<Never, NoError>) -> Signal<Never, NoError>)?) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: storyId.peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
        let presentation = origin.beginPresentation()
        defer { presentation.end() }

        guard let initialSignal = StoriesHooks.shared.resolveStory?(context, storyId) else { emptyCallback?(); return }
        let read = origin.preservingPresentation(origin.preservingPresentation(initialSignal) |> deliverOnMainQueue) |> beforeNext { storyId in
            guard let storyId else { emptyCallback?(); return }
            let storyContent = SingleStoryContentContextImpl(context: context, storyId: storyId, readGlobally: readGlobally)
            presentWhenReady(context, storyContent: storyContent, origin: origin, initial: { _ in initialId })
        } |> ignoreValues
        _ = (waiting?(read) ?? pendingToast(read, for: context.window)).start()
    }

    static func listTransition(_ initial: StoryInitialIndex?, groupId: PeerId, focused: @escaping () -> StoryContentItem?) -> StoryInitialIndex? {
        guard let initial, let transitionSlot = initial.transitionSlot else { return initial }
        return StoryInitialIndex(peerId: initial.peerId, id: initial.id, messageId: initial.messageId, transitionSlot: { peerId, messageId, storyId in
            if peerId == groupId, let item = focused(), item.storyItem.id == storyId, let author = item.itemPeer {
                return transitionSlot(author.id, messageId, storyId)
            }
            return transitionSlot(peerId, messageId, storyId)
        }, setProgress: initial.setProgress)
    }

    static func showListStory<Context: AccountContextProtocol>(context: Context, listContext: StoryListContext, peerId: PeerId, initialId: StoryInitialIndex?, analyticsContext: AnalyticsContext?) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        let storyContent = PeerStoryListContentContextImpl(context: context, peerId: peerId, listContext: listContext, initialId: initialId?.id, initialPeerId: initialId?.peerId)
        presentWhenReady(context, storyContent: storyContent, origin: origin, initial: { [weak storyContent] _ in
            listTransition(initialId, groupId: peerId) { storyContent?.stateValue?.slice?.item }
        })
    }

    struct KeyBinding: Equatable {
        let key: KeyboardKey
        let modifiers: NSEvent.ModifierFlags?
        let name: String
        let defaultPass: KeyHandlerResult
        let requiresEmptyInput: Bool
    }

    static let keyBindings: [KeyBinding] = [
        .init(key: .LeftArrow, modifiers: nil, name: "left", defaultPass: .invokeNext, requiresEmptyInput: false),
        .init(key: .RightArrow, modifiers: nil, name: "right", defaultPass: .invokeNext, requiresEmptyInput: false),
        .init(key: .UpArrow, modifiers: nil, name: "up", defaultPass: .invokeNext, requiresEmptyInput: false),
        .init(key: .DownArrow, modifiers: nil, name: "down", defaultPass: .invokeNext, requiresEmptyInput: false),
        .init(key: .Delete, modifiers: nil, name: "delete", defaultPass: .rejected, requiresEmptyInput: false),
        .init(key: .R, modifiers: [.command], name: "record", defaultPass: .rejected, requiresEmptyInput: true),
        .init(key: .Equal, modifiers: [.command], name: "zoomIn", defaultPass: .rejected, requiresEmptyInput: false),
        .init(key: .Minus, modifiers: [.command], name: "zoomOut", defaultPass: .rejected, requiresEmptyInput: false),
        .init(key: .B, modifiers: [.command], name: "formatBold", defaultPass: .rejected, requiresEmptyInput: false),
        .init(key: .U, modifiers: [.shift, .command], name: "formatUnderline", defaultPass: .rejected, requiresEmptyInput: false),
        .init(key: .P, modifiers: [.shift, .command], name: "formatSpoiler", defaultPass: .rejected, requiresEmptyInput: false),
        .init(key: .X, modifiers: [.shift, .command], name: "formatStrikethrough", defaultPass: .rejected, requiresEmptyInput: false),
        .init(key: .Backslash, modifiers: [.command], name: "formatClear", defaultPass: .rejected, requiresEmptyInput: false),
        .init(key: .U, modifiers: [.command], name: "formatUrl", defaultPass: .rejected, requiresEmptyInput: false),
        .init(key: .I, modifiers: [.command], name: "formatItalic", defaultPass: .rejected, requiresEmptyInput: false),
    ]

    static func mediaFacts(_ medias: [Media]) -> Value {
        let file = medias.first as? TelegramMediaFile
        return .record([
            "count": .int(medias.count), "image": .bool(medias.first is TelegramMediaImage),
            "sticker": .bool(file.map { $0.isSticker || $0.isAnimatedSticker || $0.isVideoSticker } ?? false),
            "video": .bool(file?.isVideo == true), "animated": .bool(file?.isAnimated == true),
            "music": .bool(file.map { $0.isMusic || $0.isMusicFile } ?? false),
        ])
    }

    static func saveableMediaFile(for story: EngineStoryItem, isOwn: Bool) -> TelegramMediaFile? {
        if let media = story.media._asMedia() as? TelegramMediaImage {
            guard let res = media.representations.last?.resource else { return nil }
            let prefix = isOwn ? "My Story" : "Story"
            return TelegramMediaFile(fileId: .init(namespace: 0, id: 0), partialReference: nil, resource: res, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/jpeg", size: nil, attributes: [.FileName(fileName: "\(prefix) \(stringForFullDate(timestamp: story.timestamp)).jpeg")], alternativeRepresentations: [])
        }
        return story.media._asMedia() as? TelegramMediaFile
    }

    private final class KeyHandlerOwner: NSObject {}

    final class Session {
        let context: any AccountContextProtocol
        let stories: StoryContentContext
        var initialId: StoryInitialIndex?
        let analyticsOrigin: AnalyticsContext
        let interactions: StoryInteraction
        let chatSession: any StoryChatSession
        let entertainmentHost: (any StoryEntertainmentHost)?
        private var pages: [StoryViewerPageControl] = []
        private var currentPage: StoryViewerPageControl?
        private var pageSerial = 0
        private var cube: (key: Int, outgoing: String, incoming: String, back: Bool, bySwipe: Bool)?
        private var cubeSerial = 0
        private let stageReady = Promise<Bool>(false)
        private var storyViewList: EngineStoryViewListContext?
        private var makeParabollic = true
        private var textInputSuggestionsView: InputSwapSuggestionsPanel?
        private var current: StoryListView? { currentPage?.list }
        let avatars: any LoomPeerAvatarSource
        let thumbnails: LoomMediaImages
        let imagePipeline: LoomImageSource

        private var arguments: StoryArguments?
        private weak var hostModal: LoomScreenModal?
        private weak var hostScreen: LoomScreenController?
        private weak var poppedReaction: CALayer?
        private weak var attachedWindow: Window?
        private var windowResizeObserver: NSObjectProtocol?
        private let keyHandlerOwner = KeyHandlerOwner()
        private var spaceTimer: SwiftSignalKit.Timer?
        private var spaceIsLong = false

        private var statePublish: ((Value) -> Void)?
        private var viewportSize: NSSize
        private var currentTooltip = Value.null
        private var tooltipDismissal = Value.null
        private var tooltipExitsAwaitingRender: Set<Int> = []
        private var tooltipRevision = 0
        private var tooltipFiles: [String: TelegramMediaFile] = [:]
        private var pendingDelete: StoryId?
        private var deleteRevision = 0
        private var reactionsControl: StoryViewerReactionsControl?
        private var likesControl: StoryHostedView<NSView>?
        private var previewThumbnailKeys: Set<String> = []
        private var currentAnalyticsScreen: AnalyticsScreen = .storiesViewer

        private let disposable = MetaDisposable()
        private let actionsDisposable = DisposableSet()
        private let updatesDisposable = MetaDisposable()
        private let inputSwapDisposable = MetaDisposable()
        private let slowModeDisposable = MetaDisposable()
        private let balanceDisposable = MetaDisposable()
        private let paidReplyDisposable = MetaDisposable()
        private let storyMutation = StoryMutation()

        private func menuProgress(_ id: Int32) -> (Bool) -> Void {
            { [weak current = self.current] pending in
                if current?.story?.storyItem.id == id { current?.setMenuPending(pending) }
            }
        }
        private let liveCallStateDisposable = MetaDisposable()
        private var overlayTimer: SwiftSignalKit.Timer?
        private var closed = false
        private var didCleanUp = false
        private let imageCacheLease = StoryImageCacheLease()
        private var appearedOnce = false
        private var started = false

        init(context: any AccountContextProtocol, stories: StoryContentContext, initialId: StoryInitialIndex?, analyticsContext: AnalyticsContext?) {
            let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
            let presentation = origin.beginPresentation()
            defer { presentation.end() }

            self.context = context
            self.stories = stories
            self.initialId = initialId
            self.analyticsOrigin = origin
            self.interactions = StoryInteraction()
            self.chatSession = StoriesHooks.shared.makeStoryChatSession(context, origin)
            self.entertainmentHost = StoriesHooks.shared.makeStoryEntertainment(context, NSMakeSize(350, 350), darkAppearance, origin)

            let bounds = context.window.contentView?.bounds ?? NSMakeRect(0, 0, 900, 700)
            self.viewportSize = bounds.size
            self.thumbnails = LoomMediaImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
            self.avatars = LoomPeerAvatars.make(account: context.account, fallback: thumbnails) { _ in .avatar(13) }
            self.imagePipeline = avatars

            self.chatSession.onInputContextDidScroll = { [weak self] in
                guard let self else { return }
                self.updateTextInputSuggestions([], context: self.context, range: NSMakeRange(0, 0), animated: true)
            }
        }

        private let presentationDisposables = DisposableSet()

        deinit { cleanup() }

        private func applyInputFormat(_ key: String, to textView: InputEditingSession) {
            let map: [String: InputViewTransformReason] = [
                "bold": .attribute(.bold), "italic": .attribute(.italic),
                "underline": .attribute(.underline), "spoiler": .attribute(.spoiler),
                "strikethrough": .attribute(.strikethrough), "clear": .clear, "url": .url,
            ]
            if let transform = map[key] { textView.inputApplyTransform(transform) }
        }

        private var playback: StoryPlayback?

        private func receive(_ value: Value) {
            guard case let .list(values) = value, let action = values.first?.asString else { return }
            let args = Array(values.dropFirst())
            switch action {
            case "stealth":
                guard args.count == 2 else { return }
                interactions.update { $0.stealthMode = .init(activeUntilTimestamp: args[0].asInt.flatMap(Int32.init(exactly:)), cooldownUntilTimestamp: args[1].asInt.flatMap(Int32.init(exactly:))) }
            case "previous", "next": stories.navigate(navigation: .item(action == "previous" ? .previous : .next))
            case "prevGroup", "nextGroup": openGroupPage(back: action == "prevGroup", bySwipe: false)
            case "restart": current?.restart()
            case "resetInput": current?.resetInputView()
            case "closeReactions": closeReactions(reactByFirst: args.first?.isTruthy == true)
            case "closeLikePanel": closeLikePanel()
            case "closeTooltip":
                if args.first?.asInt == tooltipRevision { closeTooltip(shrinks: false) }
            case "releaseTooltip": if let revision = args.first?.asInt { tooltipFiles["storyViewer:tooltipIcon:\(revision)"] = nil }
            case "openTooltipChat": if let raw = args.first?.asString.flatMap(Int64.init) { openChat(PeerId(raw), nil, nil) }
            case "openTooltipLink":
                if args.first?.asString == "premium" {
                    AppActions.perform(.featureShowPremiumBoarding, context, (context.window, .storiesSaveToGallery, false, darkAppearance, nil))
                }
            case "stopRecording": interactions.resetRecording()
            case "stopReadingText": interactions.update { $0.readingText = false }
            case "requestDelete":
                if let story = current?.story, interactions.presentation.entryId == context.peerId { deleteStory(story) }
            case "confirmDelete":
                guard args.first?.asInt == deleteRevision, let target = pendingDelete else { return }
                pendingDelete = nil
                executeDelete(target)
            case "showViewers": if let story = current?.story { showViewers(story) }
            case "toggleSpacePause":
                if args.first?.isTruthy == true {
                    if interactions.presentation.isSpacePaused { interactions.update { $0.isSpacePaused = false } }
                } else {
                    interactions.update { $0.isSpacePaused = $0.isPaused ? false : !$0.isSpacePaused }
                }
            case "startRecordingShortcut": startRecordingShortcut()
            case "zoom": if args.first?.asString == "in" { current?.zoomIn() } else { current?.zoomOut() }
            case "formatInput":
                if let key = args.first?.asString, let textView = current?.inputTextView {
                    applyInputFormat(key, to: textView)
                }
            case "prepareClose": prepareClose()
            case "swipeStart": openGroupPage(back: args.first?.isTruthy == true, bySwipe: true)
            case "cubeFinished":
                finishCube(completed: args.first?.isTruthy == true, value: args.count > 1 ? args[1].asDouble ?? 0 : 0)
            case "dragStart": interactions.update { $0._inTransition = true }
            case "dragEnd": interactions.update { $0._inTransition = false }
            case "dragStage": dragStage(CGFloat(args.first?.asDouble ?? 0), animated: args.count > 1 && args[1].isTruthy)
            case "focusInput":
                applyFirstResponder()
                showReactionsIfEmpty()
                Platform.current.haptics.perform(.levelChange, performanceTime: .default)
            case "haptic": Platform.current.haptics.perform(.levelChange, performanceTime: .default)
            case "beep": Platform.current.sounds.beep()
            default: break
            }
        }

        func build() -> LoomScreenConfiguration? {
            guard let playback = StoriesHooks.shared.storyViewer?(context, { [weak self] update in
                guard let self else { return {} }
                self.statePublish = update
                self.startIfNeeded()
                self.publishState()
                return { [weak self] in self?.statePublish = nil }
            }, { [weak self] operation, ticket in
                _ = self?.hostScreen?.handle("viewerRequest", [.string(operation), .string(ticket)])
            }) else { return nil }
            self.playback = playback
            wireArgumentsAndSubscriptions()

            let media: LoomNativeControlFactory = { [weak self] element, _ in
                guard let self else { return nil }
                switch element.style.image {
                case let name where name.hasPrefix(StoryViewerPageControl.prefix):
                    StoryListView.routeStageHits(in: self.hostScreen?.loomView, pages: { [weak self] in self?.pages.map(\.list) ?? [] }, passes: { [weak self] in self?.shouldPassStageHitThrough(atWindowPoint: $0) ?? false })
                    return self.pages.first { StoryViewerPageControl.prefix + $0.key == name }
                case "storyViewer:reactions": return self.reactionsControl
                case "storyViewer:likes": return self.likesControl
                default: return nil
                }
            }

            let layers: LoomHostedLayerFactory = { [weak self] element in
                guard let self, let (file, tinted) = self.tooltipArtwork(element.style.image) else { return nil }
                let account = self.context.account
                return StoryViewerArtwork { size, view in
                    let mediaLayer = InlineStickerItemLayer(account: account, file: file, size: size, playPolicy: .toEnd(from: 0), getColors: { _ in
                        tinted ? [.init(keyPath: "", cgColor: LoomTheme.rgb(0xffffff))] : []
                    }, ignorePreview: true)
                    mediaLayer.isPlayable = true
                    mediaLayer.superview = view
                    return (mediaLayer, nil)
                }
            }

            let modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomScreenModal = { [weak self] screen, interactions, size in
                let controller = LoomScreenModal(screen, modalInteractions: interactions, size: size)
                if let self {
                    screen.analyticsContext = self.analyticsOrigin
                    controller.analyticsContext = self.analyticsOrigin
                    self.hostModal = controller
                    self.hostScreen = screen
                    screen.onPublish = { [weak self] in self?.receive($0) }
                    screen.onStateUpdate = { [weak self, weak screen] in
                        if let view = screen?.loomView { self?.scheduleRenderedTooltipExits(in: view) }
                    }
                    screen.hostedTextInputResponder = { [weak self] in self?.current?.textResponder }
                    controller.onAppear = { [weak self] in self?.handleAppear(modal: $0) }
                }
                return controller
            }

            return LoomScreenConfiguration(
                environment: InputDataUIHooks.shared.loomEnvironment(darkAppearance),
                state: ["width": .int(Int(viewportSize.width)), "session": .string(playback.key)],
                media: media, layers: layers, images: imagePipeline, modal: modal, presentation: darkAppearance,
                meta: ["width": .double(viewportSize.width), "height": .double(viewportSize.height)], onClose: cleanup
            )
        }

        private func tooltipArtwork(_ name: String) -> (TelegramMediaFile, Bool)? {
            if let file = tooltipFiles[name] { return (file, false) }
            let parts = name.split(separator: ":").map(String.init)
            guard parts.count >= 4, parts[0] == "storyViewer", parts[1] == "tooltipAnimation",
                  !parts[3].isEmpty, parts[3].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) else { return nil }
            return (storiesBundleStickerFile(parts[3]), parts.count > 4 && parts[4] == "tint")
        }

        private func startIfNeeded() {
            guard !started else { return }
            started = true

            let signal = stories.state |> deliverOnMainQueue
            actionsDisposable.add((context.reactions.stateValue).start(next: { [weak self] reactions in
                self?.interactions.update { current in
                    current.reactions = reactions
                }
            }))

            actionsDisposable.add((context.starsContext.state |> deliverOnMainQueue).start(next: { [weak self] starsState in
                self?.chatSession.setStarsState(starsState)
            }))

            disposable.set(combineLatest(signal, stageReady.get()).start(next: { [weak self] state, _ in
                guard let self else { return }
                if state.slice == nil {
                    self.initialId = nil
                    self.requestClose()
                } else {
                    self.updateAnalyticsScreen(state.slice)
                    self.updateStoryState(context: self.context, storyContext: self.stories, initial: self.initialId)
                    let peer = state.slice?.peer._asPeer()
                    let paidMessage = state.slice?.additionalPeerData.paidMessage
                    let alwaysPaid = state.slice.map { FastSettings.needConfirmPaid($0.peer.id, price: Int(paidMessage?.value ?? 0)) } ?? false
                    let slowModeTimeout: Int32?
                    let slowModeValidUntil: Int32?
                    if let timeout = state.slice?.additionalPeerData.slowModeTimeout, state.slice?.additionalPeerData.canAvoidRestrictions == false {
                        slowModeTimeout = timeout
                        slowModeValidUntil = state.slice?.additionalPeerData.slowModeValidUntilTimestamp
                    } else {
                        slowModeTimeout = nil
                        slowModeValidUntil = nil
                    }
                    self.chatSession.updateStoryPeer(peer, paidMessage: paidMessage, alwaysPaidMessage: alwaysPaid, slowModeTimeout: slowModeTimeout, slowModeValidUntil: slowModeValidUntil, timestamp: self.context.timestamp)
                    self.entertainmentHost?.update(chatInteraction: self.chatSession.underlyingObject)
                }
            }))

            self.overlayTimer = SwiftSignalKit.Timer(timeout: 30 / 1000, repeat: true, completion: { [weak self] in
                DispatchQueue.main.async {
                    guard let self, !self.closed else { return }
                    self.interactions.update { current in
                        let modal = self.hostModal
                        current.hasMenu = LoomMenuPresenter.isShown(excluding: ["volume"]) || NSApp.windows.contains(where: { ($0 as? Window)?.name == "reactions" })
                        current.hasModal = FeatureNavigationHooks.shared.hasFeatureModal(.previewSender, modal)
                        || LoomModals.find(LoomScreenModal.self, above: modal) != nil
                        || self.hasLoomModalAbove
                        || FeatureNavigationHooks.shared.hasFeatureModal(.premiumBoarding, modal)
                        current.hasPopover = LoomPopovers.has(in: self.context.window) && !current.hasModal
                    }
                }
            }, queue: .concurrentDefaultQueue())
            self.overlayTimer?.start()

            updatesDisposable.set(context.window.keyWindowUpdater.start(next: { [weak interactions = self.interactions] windowIsKey in
                interactions?.update { current in
                    current.windowIsKey = windowIsKey
                }
            }))

            let stars = context.starsContext.state |> deliverOnMainQueue
            balanceDisposable.set(stars.start(next: { [weak self] state in
                self?.arguments?.interaction.update { current in
                    current.myStars = state?.balance
                }
            }))
        }

        private func updateAnalyticsScreen(_ slice: StoryContentContextState.FocusedSlice?) {
            let screen: AnalyticsScreen
            if case .liveStream = slice?.item.storyItem.media {
                screen = .storiesLive
            } else {
                screen = .storiesViewer
            }
            if currentAnalyticsScreen != screen {
                currentAnalyticsScreen = screen
                hostScreen?.analyticsScreen = screen
                if let hostModal {
                    hostModal.analyticsScreen = screen
                    if hostModal.isLoaded(), hostModal.view.window != nil {
                        Analytics.shared.screens.show(ObjectIdentifier(hostModal), screen: screen)
                    }
                }
            }
        }

        private func handleAppear(modal: LoomScreenModal) {
            guard !closed else { return }
            if !appearedOnce {
                appearedOnce = true
                storyMutation.resume()
            }
            if let window = (modal.window ?? modal.modal?.window ?? context.window) as Window? {
                attachWindow(window, modal: modal)
            }
            publishState()
        }

        private func attachWindow(_ window: Window, modal: LoomScreenModal) {
            resizeModal(modal: modal, window: window)
            if attachedWindow === window { return }
            detachWindowHandlers()
            attachedWindow = window

            windowResizeObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResizeNotification,
                object: window,
                queue: .main
            ) { [weak self, weak modal, weak window] _ in
                guard let self, let modal, let window else { return }
                self.resizeModal(modal: modal, window: window)
            }

            window.set(escape: { [weak self] _ -> KeyHandlerResult in
                guard let self, !self.closed, !self.isNotMainScreen else { return .rejected }
                _ = self.hostScreen?.handle("escape")
                return .invoked
            }, with: keyHandlerOwner, priority: .modal)

            window.set(handler: { [weak self] _ -> KeyHandlerResult in
                guard let self, !self.isNotMainScreen else { return .rejected }
                guard !self.interactions.presentation.inputInFocus, !self.interactions.presentation.hasModal else {
                    return .rejected
                }
                if self.spaceTimer == nil {
                    _ = self.dispatchKey("space")
                    let timer = SwiftSignalKit.Timer(timeout: 0.35, repeat: false, completion: { [weak self] in
                        self?.spaceIsLong = true
                    }, queue: .mainQueue())
                    self.spaceTimer = timer
                    timer.start()
                }
                return .invoked
            }, with: keyHandlerOwner, for: .Space, priority: .modal)

            window.set(mouseHandler: { [weak self] _ -> KeyHandlerResult in
                guard let self, !self.isNotMainScreen else { return .rejected }
                self.spaceTimer?.invalidate()
                self.spaceTimer = nil
                if self.spaceIsLong, self.interactions.presentation.isSpacePaused {
                    _ = self.hostScreen?.handle("key", [.string("spaceUp")])
                }
                self.spaceIsLong = false
                return .invokeNext
            }, with: keyHandlerOwner, for: .keyUp, priority: .modal)

            for binding in StoryViewerLoomLibrary.keyBindings {
                window.set(handler: { [weak self] _ -> KeyHandlerResult in
                    guard let self, !self.isNotMainScreen else { return .rejected }
                    if binding.requiresEmptyInput, !self.interactions.presentation.input.inputText.isEmpty {
                        return .rejected
                    }
                    return self.dispatchKey(binding.name, defaultPass: binding.defaultPass)
                }, with: keyHandlerOwner, for: binding.key, priority: .modal, modifierFlags: binding.modifiers)
            }
        }

        private func dispatchKey(_ name: String, defaultPass: KeyHandlerResult = .rejected) -> KeyHandlerResult {
            guard let view = hostScreen?.loomView else { return defaultPass }
            return view.handleTaking("key", [.string(name)]) ? .invoked : defaultPass
        }

        private func resizeModal(modal: LoomScreenModal, window: Window) {
            guard let size = window.contentView?.frame.size, size.width > 1, size.height > 1 else { return }
            viewportSize = size
            modal.modal?.resize(to: size, animated: false)
            publishState()
        }

        private func detachWindowHandlers() {
            spaceTimer?.invalidate()
            spaceTimer = nil
            spaceIsLong = false
            if let observer = windowResizeObserver {
                NotificationCenter.default.removeObserver(observer)
                windowResizeObserver = nil
            }
            attachedWindow?.removeAllHandlers(for: keyHandlerOwner)
            attachedWindow = nil
        }

        private var isNotMainScreen: Bool {
            let p = interactions.presentation
            return p.hasModal || p.hasPopover || p.hasMenu || hasLoomModalAbove
        }

        private var hasLoomModalAbove: Bool {
            guard let hostModal, let window = hostModal.modal?.window else { return false }
            let controllers = LoomModals.controllers(in: window)
            guard let index = controllers.firstIndex(where: { $0 === hostModal }) else { return false }
            return controllers.dropFirst(index + 1).contains { $0 is LoomScreenModal }
        }

        private func shouldPassStageHitThrough(atWindowPoint windowPoint: NSPoint) -> Bool {
            if interactions.presentation.hasLikePanel {
                return true
            }
            guard let loomView = hostScreen?.loomView else { return false }
            let point = loomView.convert(windowPoint, from: nil)
            if let close = loomView.element(id: "close"), loomView.rect(of: close).contains(point) {
                return true
            }
            if currentTooltip != .null, let tooltip = loomView.element(id: "tooltip.\(tooltipRevision)"), loomView.rect(of: tooltip).contains(point) {
                return true
            }
            return StoryViewerLoomLibrary.navigationTakesHit(at: point, in: loomView)
        }

        private func makePage(entry: StoryContentContextState.FocusedSlice?) -> StoryViewerPageControl {
            let view = StoryListView(frame: viewportSize.bounds)
            view.setArguments(arguments)
            view.update(context: context, entry: entry)
            view.motionHost = { [weak self] in self?.hostScreen?.loomView }
            pageSerial += 1
            let page = StoryViewerPageControl(key: String(pageSerial), list: view)
            page.onSlot = { [weak self, weak page] size in
                guard let self, let page, page === self.currentPage else { return }
                if size.width > 0, size.height > 0 { self.viewportSize = size }
                self.publishState()
            }
            return page
        }

        private func updatePages(initial: StoryInitialIndex?) {
            guard let state = stories.stateValue else { return }
            if let current {
                let slice: StoryContentContextState.FocusedSlice?
                if state.slice?.peer.id == current.id {
                    slice = state.slice
                } else if state.nextSlice?.peer.id == current.id {
                    slice = state.nextSlice
                } else if state.previousSlice?.peer.id == current.id {
                    slice = state.previousSlice
                } else {
                    slice = nil
                }
                if let slice {
                    current.update(context: context, entry: slice)
                }
            }
            if currentPage == nil, let entry = state.slice {
                let page = makePage(entry: entry)
                pages = [page]
                currentPage = page
                stageReady.set(page.list.getReady)
                let entryId = entry.peer.id
                actionsDisposable.add((stageReady.get() |> filter { $0 } |> take(1) |> deliverOnMainQueue).start(next: { [weak self, weak storyView = page.list] _ in
                    self?.hostScreen?.set("stageReady", .bool(true))
                    storyView?.animateAppearing(from: initial?.transitionSlot?(entryId, initial?.messageId, entry.item.storyItem.id))
                }))
            }
            if let current {
                current.updateLayout(size: current.frame.size, transition: .immediate)
            }
        }

        private func openGroupPage(back: Bool, bySwipe: Bool) {
            guard !interactions.presentation.inTransition else { return }
            let nextGroup = back ? stories.stateValue?.previousSlice : stories.stateValue?.nextSlice
            guard nextGroup != nil || bySwipe else { return }
            interactions.update { $0._inTransition = true }
            interactions.flushPauses()
            let page = makePage(entry: nextGroup)
            let previous = currentPage
            currentPage = page
            if back { pages.insert(page, at: 0) } else { pages.append(page) }
            if let previous {
                cubeSerial += 1
                cube = (cubeSerial, previous.key, page.key, back, bySwipe)
            }
            publishState()
            hostScreen?.loomView?.updateNow()
            guard let cube, cube.incoming == page.key else { return }
            publishState()
            if !bySwipe {
                DispatchQueue.main.async { [weak self] in
                    _ = self?.hostScreen?.handle("cubeRun", [.int(cube.key)])
                }
            }
        }

        private func finishCube(completed: Bool, value: Double) {
            guard let cube else { return }
            self.cube = nil
            if completed {
                if cube.bySwipe {
                    interactions.update { $0._inTransition = false }
                    stories.navigate(navigation: .peer(cube.back ? .previous : .next))
                } else {
                    stories.navigate(navigation: .peer(cube.back ? .previous : .next))
                    interactions.update { $0._inTransition = false }
                }
                removePage(pages.first { $0.key == cube.outgoing })
            } else {
                returnPage(cube.outgoing)
                _ = hostScreen?.handle("swipeCancelled", [.bool(cube.back), .double(value)])
            }
            publishState()
        }

        private func cubeValue() -> Value {
            guard let cube, let page = pages.first(where: { $0.key == cube.incoming }) else { return .null }
            let box = page.list.containerBox
            return .record([
                "key": .int(cube.key),
                "outgoing": .string(cube.outgoing),
                "incoming": .string(cube.incoming),
                "direction": .string(cube.back != LoomView.interfaceRightToLeft ? "right" : "left"),
                "x": .double(Double(box.minX)), "y": .double(Double(box.minY)),
                "w": .double(Double(box.width)), "h": .double(Double(box.height)),
            ])
        }

        private func removePage(_ page: StoryViewerPageControl?) {
            guard let page, page !== currentPage else { return }
            pages.removeAll { $0 === page }
            publishState()
        }

        private func returnPage(_ key: String) {
            guard let page = pages.first(where: { $0.key == key }) else { return }
            let cancelled = currentPage
            currentPage = page
            pages.removeAll { $0 === cancelled }
            interactions.update { $0._inTransition = false }
            publishState()
        }

        private func dragStage(_ offset: CGFloat, animated: Bool) {
            guard let page = currentPage else { return }
            page.dragOffset = offset
            page.list.move(to: NSMakePoint(page.list.frame.minX, page.slot.minY + offset), animated: animated)
            guard let view = reactionsControl?.hostedView else { return }
            let reactionsTarget = NSMakePoint(view.frame.minX, page.list.storyBottom - view.frame.height + 15 + offset)
            if animated { view._change(pos: reactionsTarget, animated: true) } else { view.setFrameOrigin(reactionsTarget) }
        }

        private func playReaction(_ reaction: StoryReactionAction) {
            guard let arguments else { return }
            let context = arguments.context

            var file: TelegramMediaFile?
            var effectFileId: Int64?
            var effectFile: TelegramMediaFile?
            switch reaction.item {
            case let .custom(_, f):
                file = f
                effectFileId = f?.fileId.id
            case let .builtin(string):
                let found = context.reactions.available?.reactions.first(where: { $0.value.string.withoutColorizer == string.withoutColorizer })
                file = found?.selectAnimation._parse()
                effectFile = found?.aroundAnimation?._parse()
            case .stars:
                break
            }

            guard let icon = file, let current, let frame = current.reactionOverlayFrame() else { return }

            let overlay = View(frame: frame)
            overlay.isEventLess = true
            current.addOverlay(overlay)

            let finish: () -> Void = { [weak overlay] in
                if let overlay {
                    performSubviewRemoval(overlay, animated: true, scale: true)
                }
            }

            let parabollic = makeParabollic
            let play: (NSView, TelegramMediaFile) -> Void = { [weak self] container, icon in
                let layer = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: icon.fileId.id, file: icon, emoji: ""), size: NSMakeSize(100, 100), playPolicy: .once)
                layer.isPlayable = true
                layer.frame = NSMakeRect((container.frame.width - layer.frame.width) / 2, (container.frame.height - layer.frame.height) / 2, layer.frame.width, layer.frame.height)
                container.layer?.addSublayer(layer)

                if let effectFileId {
                    if let player = FeatureSceneEffectsHooks.makeCustomReactionEffectView(frame: NSMakeSize(600, 600).bounds, context: context, fileId: effectFileId, onFinish: finish) {
                        player.frame = CGRect(origin: CGPoint(x: (container.frame.width - player.frame.width) / 2, y: (container.frame.height - player.frame.height) / 2), size: player.frame.size)
                        container.addSubview(player)
                    }
                } else if let effectFile {
                    let player = InlineStickerItemLayer(account: context.account, file: effectFile, size: NSMakeSize(300, 300), playPolicy: .playCount(1))
                    player.isPlayable = true
                    player.frame = NSMakeRect((container.frame.width - player.frame.width) / 2, (container.frame.height - player.frame.height) / 2, player.frame.width, player.frame.height)
                    container.layer?.addSublayer(player)
                    player.triggerOnState = (.finished, { [weak player] _ in
                        player?.removeFromSuperlayer()
                        finish()
                    })
                }
                if !parabollic {
                    self?.playReactionPop(on: layer)
                }
            }

            let layer = InlineStickerItemLayer(account: context.account, file: icon, size: NSMakeSize(50, 50))
            let completed: (Bool) -> Void = { [weak overlay] _ in
                DispatchQueue.main.async {
                    Platform.current.haptics.perform(.levelChange, performanceTime: .default)
                    DispatchQueue.main.async {
                        if let container = overlay {
                            play(container, icon)
                        }
                    }
                }
            }
            if let fromRect = reaction.fromRect, makeParabollic {
                let toRect = overlay.convert(overlay.frame.size.bounds, to: nil)
                let from = fromRect.origin.offsetBy(dx: fromRect.width / 2, dy: fromRect.height / 2)
                let to = toRect.origin.offsetBy(dx: toRect.width / 2, dy: toRect.height / 2)
                LoomParabola.animate(layer, fromPoint: from, toPoint: to, in: context.window, completion: completed)
            } else {
                completed(true)
            }
            makeParabollic = true
        }

        private func playReactionPop(on layer: CALayer) {
            guard let view = hostScreen?.loomView else { return }
            if let poppedReaction { view.stopMirroringKeyframes(onto: poppedReaction) }
            if view.handle("reactionPop"), view.mirrorKeyframes(of: "reaction.pop", onto: layer) {
                poppedReaction = layer
            }
        }

        private func animateDisappear(_ initialId: StoryInitialIndex?) {
            guard let current else { return }
            let control = current.id.flatMap { id in initialId?.transitionSlot?(id, initialId?.messageId, current.storyId?.base as? Int32) }
            current.animateDisappearing(to: control)
        }

        private func updateTextInputSuggestions(_ files: [TelegramMediaFile], context: any AccountContextProtocol, range: NSRange, animated: Bool) {
            if !files.isEmpty, let current, let textView = current.inputTextView {
                let currentPanel: InputSwapSuggestionsPanel
                let isNew: Bool
                if let view = textInputSuggestionsView {
                    currentPanel = view
                    isNew = false
                } else {
                    currentPanel = InputSwapSuggestionsPanel(inputView: textView, anchorView: textView.scrollView, textContent: textView.scrollView.contentView, relativeView: current.overlaySurface() ?? current.container, window: context.window, context: context, presentation: darkAppearance, highlightRect: { [weak textView] range, whole in
                        return textView?.highlight(for: range, whole: whole) ?? .zero
                    })
                    textInputSuggestionsView = currentPanel
                    isNew = true
                }
                currentPanel.apply(files, range: range, animated: animated, isNew: isNew)
            } else if let view = textInputSuggestionsView {
                view.close(animated: animated)
                textInputSuggestionsView = nil
            }
        }

        private func requestClose() {
            if let screen = hostScreen, screen.handle("requestClose") {
                return
            }
            prepareClose()
            hostModal?.closeDirectly()
        }

        private func prepareClose() {
            guard !closed else { return }
            closed = true
            storyMutation.suspend()
            paidReplyDisposable.dispose()
            imageCacheLease.end()
            detachWindowHandlers()
            animateDisappear(initialId)
            interactions.update { current in
                current.closed = true
                _ = current.mediaCall?.call?.leave(terminateIfPossible: false).start()
                current.mediaCall = nil
            }
        }

        private func cleanup() {
            guard !didCleanUp else { return }
            didCleanUp = true
            prepareClose()
            playback?.close()
            playback = nil
            statePublish = nil
            presentationDisposables.dispose()
            overlayTimer?.invalidate()
            overlayTimer = nil
            disposable.dispose()
            updatesDisposable.dispose()
            inputSwapDisposable.dispose()
            actionsDisposable.dispose()
            slowModeDisposable.dispose()
            balanceDisposable.dispose()
            paidReplyDisposable.dispose()
            storyMutation.dispose()
            tooltipFiles.removeAll()
            tooltipExitsAwaitingRender.removeAll()
            liveCallStateDisposable.dispose()
            chatSession.clean()
        }

        private func purchaseStarsForReply(amount: Int64, origin: AnalyticsContext, cancelled: @escaping () -> Void = {}, send: @escaping (AnalyticsContext) -> Void) {
            let action = chatSession.captureDeferredSendAction()
            let replyIsCurrent = interactions.captureReplyValidity()
            paidReplyDisposable.set(nil)
            if AppActions.perform(.featureShowStarsPurchaseForStoryReply, context, (context.window, amount, origin, { [weak self] paid in
                guard let self, !self.closed, paid, replyIsCurrent(), action.isAvailable() else { cancelled(); return }
                let balance = self.context.starsContext.state |> map { $0?.balance.value } |> deliverOnMainQueue
                let ready = storyPaidReplyBalanceReady(balance, required: amount, isCurrent: { [weak self] in self?.closed == false && replyIsCurrent() && action.isAvailable() })
                self.paidReplyDisposable.set(ready.start(next: { [weak self] in
                    guard let self, !self.closed, replyIsCurrent(), action.takeIfCurrent() else { cancelled(); return }
                    send(origin)
                }))
                self.context.starsContext.load(force: true)
            })) == nil {
                cancelled()
            }
        }

        private func applyFirstResponder() {
            _ = (attachedWindow ?? context.window).makeFirstResponder(current?.textResponder)
        }

        private func updateStoryState(context: any AccountContextProtocol, storyContext: StoryContentContext, initial: StoryInitialIndex?) {
            guard let state = storyContext.stateValue else { return }

            var updated = false
            interactions.update(animated: false) { current in
                updated = current.entryId != state.slice?.peer.id || current.focusedStoryId != state.slice?.mediaId
                current.entryId = state.slice?.peer.id
                current.focusedStoryId = state.slice?.mediaId
                current.canRecordVoice = state.slice?.additionalPeerData.areVoiceMessagesAvailable == true
                current.canViewStats = state.slice?.additionalPeerData.canViewStats == true
                if updated {
                    current.magnified = false
                    current.readingText = false
                    current.mouseDown = false
                    current.longDown = false
                    _ = current.mediaCall?.call?.leave(terminateIfPossible: false).start()
                    current.mediaCall = nil

                    if case let .liveStream(liveStream) = state.slice?.item.storyItem.media {
                        let initialCall = EngineGroupCallDescription(
                            id: liveStream.call.id,
                            accessHash: liveStream.call.accessHash,
                            title: nil,
                            scheduleTimestamp: nil,
                            subscribedToScheduled: false,
                            isStream: liveStream.kind == .rtmp
                        )
                        current.mediaCall = .init(call: PresentationGroupCallImpl(
                            accountContext: context,
                            initialCall: (initialCall, .id(id: liveStream.call.id, accessHash: liveStream.call.accessHash)),
                            internalId: CallSessionInternalId(),
                            peerId: state.slice?.mediaPeer.id,
                            isChannel: false,
                            invite: nil,
                            joinAsPeerId: nil,
                            initialInfo: nil,
                            isStream: true,
                            streamPeerId: state.slice?.mediaPeer.id,
                            keyPair: nil,
                            conferenceSourceId: nil,
                            isConference: false,
                            initialOutput: .init(isMuted: true),
                            isLiveStream: true
                        ), test: Platform.current.input.currentEvent?.modifiers.contains(.command) == true)
                    }
                }
            }

            if let call = interactions.presentation.mediaCall?.call {
                liveCallStateDisposable.set(combineLatest(queue: .mainQueue(), call.members, call.state, call.messagesState).startStandalone(next: { [weak self] members, state, messages in
                    self?.interactions.update { current in
                        current.mediaCall?.members = members
                        current.mediaCall?.state = state
                        current.mediaCall?.messages = messages
                        let callValue = current.mediaCall?.test == true ? 35 : state.messagesEnabled?.sendPaidMessagesStars ?? 0
                        let currentValue = current.messageStarPrice ?? 0
                        if callValue > 0 {
                            current.messageStarPrice = max(callValue, currentValue)
                        }
                    }
                }))
            } else {
                liveCallStateDisposable.set(nil)
            }

            updatePages(initial: initial)

            if updated {
                closeTooltip()
                if let slice = state.slice {
                    let peerId = slice.mediaPeer.id
                    let story = slice.item.storyItem
                    let accept = peerId == context.peerId || (peerId == slice.peer.id && slice.additionalPeerData.canViewStats)
                    storyViewList = accept ? playback?.viewers(peerId, story) : nil
                } else {
                    storyViewList = nil
                }
            }

            updateAdjacentPreviews(state: state)
            publishState()
        }

        private func updateAdjacentPreviews(state: StoryContentContextState) {
            var peers: [Peer] = []
            var items: [String: LoomMediaImages.Item] = [:]
            for (side, slice) in [("prev", state.previousSlice), ("next", state.nextSlice)] {
                guard let slice else { continue }
                let peer = slice.peer._asPeer()
                peers.append(peer)
                if let item = makeStoryPreviewItem(peer: peer, story: slice.item.storyItem) {
                    items[previewMediaKey(side: side, slice: slice)] = item
                }
            }
            if !peers.isEmpty { avatars.update(peers) }
            let nextKeys = Set(items.keys)
            let stale = Array(previewThumbnailKeys.subtracting(nextKeys))
            if !stale.isEmpty { thumbnails.remove(stale) }
            if !items.isEmpty { thumbnails.update(items) }
            previewThumbnailKeys = nextKeys
        }

        private func previewMediaKey(side: String, slice: StoryContentContextState.FocusedSlice) -> String {
            "\(side)-\(slice.peer.id.toInt64())-\(slice.item.storyItem.id)"
        }

        private func makeStoryPreviewItem(peer: Peer, story: EngineStoryItem) -> LoomMediaImages.Item? {
            guard let reference = PeerReference(peer) else { return nil }
            let account = context.account
            let media = story.media._asMedia()
            if let image = media as? TelegramMediaImage {
                let imageReference = ImageMediaReference.story(peer: reference, id: story.id, media: image)
                return .init(media: image, dimensions: image.representations.first?.dimensions.size) { scale in
                    chatMessagePhoto(account: account, imageReference: imageReference, toRepresentationSize: NSMakeSize(10_000, 10_000), scale: scale, synchronousLoad: false, autoFetchFullSize: true)
                }
            }
            if let file = media as? TelegramMediaFile {
                let fileReference = FileMediaReference.story(peer: reference, id: story.id, media: file)
                return .init(media: file, dimensions: file.dimensions?.size) { scale in
                    chatMessageVideo(account: account, fileReference: fileReference, scale: scale)
                }
            }
            return nil
        }

        private func showReactionsIfEmpty() {
            guard interactions.presentation.input.inputText.isEmpty, interactions.presentation.mediaCall == nil,
                  let entryId = interactions.presentation.entryId else { return }
            _ = storyReactions(context: context, peerId: entryId, react: makeReactAction(), onClose: { [weak self] in self?.closeReactions() }).start(next: { [weak self] host in
                if let host { self?.showReactions(host) }
            })
        }

        private func showReactions(_ host: any StoryReactionsListHost) {
            guard current != nil, !interactions.presentation.hasReactions, reactionsControl == nil else { return }
            reactionsControl = StoryViewerReactionsControl(host: host)
            interactions.update { $0.hasReactions = true }
            publishState()
        }

        private func closeReactions(reactByFirst: Bool = false) {
            if reactByFirst, let reactionsControl {
                makeParabollic = false
                reactionsControl.invokeFirst()
                return
            }
            let hadReactions = reactionsControl != nil
            reactionsControl = nil
            var resetInput = false
            if interactions.presentation.input.inputText.isEmpty, hadReactions, !interactions.presentation.hasPopover {
                current?.resetInputView()
                resetInput = true
            }
            interactions.update {
                $0.hasReactions = false
                if resetInput { $0.inputInFocus = false }
            }
            publishState()
        }

        private func showLikePanel(_ view: NSView) {
            guard current != nil, likesControl == nil else { return }
            likesControl = StoryHostedView(view: view)
            interactions.update { $0.hasLikePanel = true }
            publishState()
        }

        private func closeLikePanel() {
            likesControl = nil
            interactions.update { $0.hasLikePanel = false }
            publishState()
        }

        private func closeTooltip(shrinks: Bool = true) {
            guard currentTooltip != .null else { return }
            currentTooltip = .null
            if let layer = hostScreen?.loomView?.element(id: "tooltip.\(tooltipRevision)")?.renderObject as? CALayer {
                let center = CGPoint(x: layer.bounds.width / 2, y: layer.bounds.height / 2)
                let scale = System.backingScale
                let pivot = CGPoint(x: floorToScreenPixels(scale, center.x) - center.x, y: floorToScreenPixels(scale, center.y) - center.y)
                tooltipDismissal = .record(["revision": .int(tooltipRevision), "shrinks": .bool(shrinks),
                                            "pivotX": .double(Double(pivot.x)), "pivotY": .double(Double(pivot.y))])
                tooltipExitsAwaitingRender.insert(tooltipRevision)
            } else {
                tooltipDismissal = .null
                tooltipFiles["storyViewer:tooltipIcon:\(tooltipRevision)"] = nil
            }
            publishState()
        }

        private func scheduleRenderedTooltipExits(in view: LoomView) {
            guard !tooltipExitsAwaitingRender.isEmpty else { return }
            let rendered = tooltipExitsAwaitingRender.filter { revision in
                let element = view.element(id: "tooltip.leaving.\(revision)")
                return (element?.renderObject as? CALayer)?.opacity == 0
            }
            tooltipExitsAwaitingRender.subtract(rendered)
            for revision in rendered {
                _ = view.runtime.handle("tooltipExitStarted", [.int(revision)])
            }
        }

        private func showTooltip(_ source: StoryTooltipSource) {
            current?.resetInputView()
            closeTooltip()

            guard current != nil, let entryId = interactions.presentation.entryId else {
                return
            }

            var fields: [String: Value]
            var reactionFile: TelegramMediaFile?
            switch source {
            case let .media(medias):
                fields = ["kind": .string("media"), "media": StoryViewerLoomLibrary.mediaFacts(medias)]
            case let .reaction(reaction):
                fields = ["kind": .string("reaction")]
                switch reaction.item {
                case let .custom(_, file):
                    reactionFile = file
                case let .builtin(string):
                    reactionFile = context.reactions.available?.reactions.first(where: { $0.value.string == string })?.selectAnimation._parse()
                case .stars:
                    break
                }
            case .text:
                fields = ["kind": .string("message")]
            case let .pinned(peer, pinned):
                fields = ["kind": .string(pinned ? "pinned" : "unpinned"), "channel": .bool(peer.isChannel)]
            case let .notice(kind, argument):
                fields = ["kind": .string(kind), "argument": argument.map(Value.string) ?? .null]
            case let .privacy(peer, closeFriends, contacts):
                fields = ["kind": .string("privacy"), "argument": .string(peer.compactDisplayTitle), "closeFriends": .bool(closeFriends), "contacts": .bool(contacts)]
            case let .countdown(kind, seconds):
                fields = ["kind": .string(kind), "seconds": .int(seconds)]
            case let .restricted(text):
                fields = ["kind": .string("restricted"), "argument": .string(text)]
            case let .tooltip(text, animation):
                fields = ["kind": .string("custom"), "argument": .string(text), "animation": .string(animation)]
            }

            tooltipRevision += 1
            let rev = tooltipRevision
            let iconKey = reactionFile == nil ? "" : "storyViewer:tooltipIcon:\(rev)"
            if let reactionFile { tooltipFiles[iconKey] = reactionFile }
            fields["revision"] = .int(rev)
            fields["icon"] = .string(iconKey)
            fields["entryId"] = .string(String(entryId.toInt64()))
            currentTooltip = .record(fields)
            publishState()
        }

        func deleteStory(_ story: StoryContentItem) {
            guard !closed, storyMutation.canStart, let peerId = story.peerId else { return }
            deleteRevision += 1
            pendingDelete = StoryId(peerId: peerId, id: story.storyItem.id)
            _ = hostScreen?.handle("confirmStoryDelete", [.int(deleteRevision)])
        }

        func notice(_ kind: String) {
            _ = hostScreen?.handle("notice", [.string(kind)])
        }

        private func executeDelete(_ target: StoryId) {
            guard !closed, storyMutation.canStart, let playback else { return }
            storyMutation.run(playback.delete(target.peerId, target.id), pending: menuProgress(target.id), failed: { [weak self] in self?.notice("error") }) { [weak self] _ in
                guard let self, !self.closed, let slice = self.stories.stateValue?.slice, slice.mediaId == target else { return }
                _ = self.hostScreen?.handle("storyDeleted", [.bool(slice.nextItemId != nil), .bool(slice.previousItemId != nil)])
            }
        }

        private func beginRecording(autohold: Bool, via: AnalyticsValues.Via?) {
            if !interactions.presentation.canRecordVoice {
                current?.showVoiceError()
            } else {
                let analyticsContext = chatSession.peer.map { chatSession.captureAnalyticsContext(inherited: nil, sourcePeerId: $0.id) } ?? Analytics.shared.unresolvedContext()
                interactions.startRecording(context: context, analyticsContext: analyticsContext, autohold: autohold, via: via, sendMedia: { [weak chatSession = self.chatSession] medias in
                    chatSession?.sendMediaObserved(medias, analyticsContext: analyticsContext)
                }, sendRecordingMedia: { [weak chatSession = self.chatSession] medias, request in
                    guard let chatSession else {
                        request?.end()
                        return
                    }
                    chatSession.sendRecordingMediaObserved(medias, analyticsContext: analyticsContext, request: request)
                })
            }
        }

        private func startRecordingShortcut() {
            guard interactions.presentation.input.inputText.isEmpty else { return }
            beginRecording(autohold: true, via: .shortcut)
        }

        private func previewValue(side: String, slice: StoryContentContextState.FocusedSlice?) -> Value {
            guard let slice else { return .null }
            let peer = slice.peer._asPeer()
            let key = previewMediaKey(side: side, slice: slice)
            let mediaName = previewThumbnailKeys.contains(key) ? LoomMediaImages.name(key) : ""
            return .record([
                "peerId": .string(String(peer.id.toInt64())),
                "title": .string(peer.compactDisplayTitle),
                "avatar": .string(LoomPeerAvatars.name(peer.id)),
                "mediaKey": .string(mediaName),
            ])
        }

        private func publishState() {
            guard let statePublish else { return }
            let p = interactions.presentation
            let contentState = stories.stateValue
            let current = self.current
            let isOwnStory = current?.story?.peerId == context.peerId
            let hasOverlayModal = hasLoomModalAbove

            let reactionsSize = reactionsControl?.hostedView.frame.size ?? .zero
            let likesSize = likesControl?.hostedView.frame.size ?? .zero

            statePublish(.record([
                "ready": .bool(current != nil),
                "viewportWidth": .double(Double(viewportSize.width)),
                "viewportHeight": .double(Double(viewportSize.height)),
                "contentWidth": current.map { .double(Double($0.contentWidth)) } ?? .null,
                "storyBottom": current.map { .double(Double($0.storyBottom)) } ?? .null,
                "itemAfter": .bool(contentState?.slice?.nextItemId != nil),
                "itemBefore": .bool(contentState?.slice?.previousItemId != nil),
                "hasNextSlice": .bool(contentState?.nextSlice != nil),
                "hasPrevSlice": .bool(contentState?.previousSlice != nil),
                "hasMenu": .bool(p.hasMenu),
                "hasPopover": .bool(p.hasPopover),
                "inTransition": .bool(p.inTransition),
                "isNotMainScreen": .bool(isNotMainScreen),
                "hasModal": .bool(p.hasModal),
                "hasOverlayModal": .bool(hasOverlayModal),
                "hasReactions": .bool(reactionsControl != nil),
                "reactionsWidth": .double(Double(reactionsSize.width)),
                "reactionsHeight": .double(Double(reactionsSize.height)),
                "hasLikePanel": .bool(likesControl != nil),
                "likesWidth": .double(Double(likesSize.width)),
                "likesHeight": .double(Double(likesSize.height)),
                "isInputFocused": .bool(p.inputInFocus),
                "isTextEmpty": .bool(p.input.inputText.isEmpty),
                "isReadingText": .bool(p.readingText),
                "isRecording": .bool(p.inputRecording != nil),
                "isOwnStory": .bool(isOwnStory),
                "pages": .list(pages.map { .string($0.key) }),
                "hasStory": .bool(current?.id != nil && current?.story != nil),
                "hasInput": .bool(current?.hasInput == true),
                "ownGroup": .bool(current?.id == context.peerId),
                "isChannel": .bool(contentState?.slice?.peer._asPeer().isChannel == true),
                "prevPreview": previewValue(side: "prev", slice: contentState?.previousSlice),
                "nextPreview": previewValue(side: "next", slice: contentState?.nextSlice),
                "tooltip": currentTooltip,
                "tooltipDismissal": tooltipDismissal,
                "cube": cubeValue(),
            ]))
        }

        private func applyChatInput(effectiveInput: ChatTextInputState, isEmojiSection: Bool, slowMode: SlowMode?, queryChanged: Bool, animated: Bool) {
            interactions.update { current in
                if let entryId = current.entryId {
                    current.inputs[entryId] = effectiveInput
                }
                current.emojiState = isEmojiSection ? .emoji : .stickers
            }
            if let current = self.current {
                if queryChanged {
                    current.inputView?.updateInputContext(chatSession: chatSession, animated: animated)
                }
            }

            if let until = slowMode?.validUntil, until > context.timestamp {
                let signal = Signal<Void, NoError>.single(Void()) |> then(.single(Void()) |> delay(0.2, queue: .mainQueue()) |> restart)
                slowModeDisposable.set(signal.start(next: { [weak self] in
                    guard let self else { return }
                    if until < self.context.timestamp {
                        self.arguments?.interaction.update { current in
                            current.slowMode = slowMode?.withUpdatedTimeout(nil)
                        }
                    } else {
                        self.arguments?.interaction.update { current in
                            current.slowMode = slowMode?.withUpdatedTimeout(until - self.context.timestamp)
                        }
                    }
                }))
            } else {
                slowModeDisposable.set(nil)
                if let slowMode, slowMode.timeout != nil {
                    DispatchQueue.main.async { [weak self] in
                        self?.arguments?.interaction.update { current in
                            current.slowMode = slowMode.withUpdatedTimeout(nil)
                        }
                    }
                }
            }
            updateStage(animated: animated)
        }

        private func applyStoryState(_ value: StoryInteraction.State, previous oldValue: StoryInteraction.State, animated: Bool) {
            chatSession.updateEffectiveInputState(value.input)

            if value.input != oldValue.input || value.inputInFocus != oldValue.inputInFocus {
                if value.input.inputText.isEmpty, value.inputInFocus {
                    showReactionsIfEmpty()
                } else {
                    closeReactions()
                }
                chatSession.setSelectionState(active: !value.inputInFocus)
            }
            if value.hasReactions != oldValue.hasReactions, !value.hasReactions {
                closeReactions()
            }
            if value.closed {
                closeReactions()
                closeTooltip()
            }

            if value.input != oldValue.input || value.inputInFocus != oldValue.inputInFocus {
                let input = value.input
                var cleanup = true
                if value.inputInFocus, let (stringRange, types, _) = textInputStateContextQueryRangeAndType(input, includeContext: false), types.contains(.swapEmoji) {
                    let range = NSRange(string: input.inputText, range: stringRange)
                    if !input.isAnimatedEmoji(at: range) {
                        let query = String(input.inputText[stringRange])
                        let signal = InputSwapSuggestionsPanelItems(query, peerId: chatSession.peerId, context: context)
                        |> deliverOnMainQueue
                        inputSwapDisposable.set(signal.start(next: { [weak self] files in
                            if let self {
                                self.updateTextInputSuggestions(files, context: self.context, range: range, animated: animated)
                            }
                        }))
                        cleanup = false
                    }
                }
                if cleanup {
                    updateTextInputSuggestions([], context: context, range: NSMakeRange(0, 0), animated: animated)
                    inputSwapDisposable.set(nil)
                }
            }
            updateStage(animated: animated)
        }

        private func updateStage(animated: Bool) {
            let transition: ContainedViewLayoutTransition = animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate
            if let current {
                current.updateLayout(size: current.frame.size, transition: transition)
            }
            publishState()
        }

        private func setLocked(_ locked: Bool) { interactions.update { $0.lock = locked } }
        private var canAvoidGroupRestrictions: Bool { stories.stateValue?.slice?.additionalPeerData.canAvoidRestrictions == true }

        private func captureStoryReplyContext(_ peerId: PeerId) -> AnalyticsContext {
            guard let peer = chatSession.peer else { return Analytics.shared.unresolvedContext() }
            return chatSession.captureAnalyticsContext(inherited: nil, sourcePeerId: peer.id).restricting(peerId: peerId)
        }

        private func wireArgumentsAndSubscriptions() {
            chatSession.onInputStateChanged = { [weak self] effectiveInput, isEmojiSection, slowMode, queryChanged, animated in
                self?.applyChatInput(effectiveInput: effectiveInput, isEmojiSection: isEmojiSection, slowMode: slowMode, queryChanged: queryChanged, animated: animated)
            }
            presentationDisposables.add(chatSession.startObservingInput())

            var previousStory = interactions.presentation
            presentationDisposables.add((interactions.presentationUpdates |> deliverOnMainQueue).start(next: { [weak self] update in
                let oldValue = previousStory
                previousStory = update.value
                guard update.value != oldValue else { return }
                self?.applyStoryState(update.value, previous: oldValue, animated: update.animated)
            }))

            let arguments = StoryArguments(context: context, interaction: interactions, chatSession: chatSession, actions: self)
            self.arguments = arguments

            entertainmentHost?.update(chatInteraction: chatSession.underlyingObject)
            entertainmentHost?.updateEmojiPanel(chatInteraction: chatSession.underlyingObject)

            chatSession.onToggleSendAs = { [weak interactions = self.interactions] peerId in
                interactions?.presentation.mediaCall?.call?.setDefaultSendAs(peerId)
            }
            chatSession.onSendAppFile = { [weak self] file, inheritedContext, stickerRequest in
                guard let self else { stickerRequest?.end(); return }
                self.handleSendStoryFile(file: file, inheritedContext: inheritedContext, stickerRequest: stickerRequest)
            }
            chatSession.onSendPlainText = { [weak self] text in
                _ = self?.interactions.appendText(Updated_ChatTextInputState(string: text))
                self?.applyFirstResponder()
            }
            chatSession.onAppendAttributedText = { [weak self] attr in
                guard let self, let arguments = self.arguments else { return }
                let maxEmoji = arguments.interaction.presentation.inputLimits.emojis
                if attr.string.emojis.count + arguments.interaction.presentation.input.inputText.emojis.count > maxEmoji {
                    self.notice("emojiLimit")
                } else {
                    _ = self.interactions.appendText(attr)
                }
                self.applyFirstResponder()
            }
            chatSession.onPresentPreviewSenderWithJourney = { [weak self] urls, asMedia, caption, inheritedContext, journey in
                guard let self else { journey?.discard(); return }
                self.handlePresentPreviewSender(urls: urls, asMedia: asMedia, caption: caption, inheritedContext: inheritedContext, journey: journey)
            }
            chatSession.onSendMediasWithAnalytics = { [weak self] medias, caption, isCollage, additionText, silent, atDate, isSpoiler, messageEffect, leadingText, submission, part, spoilerIndices in
                guard let self else { submission?.discard(); return }
                self.handleSendMediasWithAnalytics(medias: medias, caption: caption, isCollage: isCollage, additionText: additionText, silent: silent, atDate: atDate, isSpoiler: isSpoiler, messageEffect: messageEffect, leadingText: leadingText, submission: submission, part: part, spoilerIndices: spoilerIndices)
            }
            let forwardStoryMedia: ([MediaSenderContainer], AnalyticsMediaJourney?, AnalyticsContext?, AnalyticsRecordingRequest?) -> Void = { [weak self] container, journey, inheritedContext, recordingRequest in
                guard let self else {
                    journey?.discard()
                    if container.isEmpty { recordingRequest?.fail(.preparation) } else { recordingRequest?.end() }
                    return
                }
                self.handleSendStoryMedia(container: container, journey: journey, inheritedContext: inheritedContext, recordingRequest: recordingRequest)
            }
            chatSession.onSendMediaWithJourney = { forwardStoryMedia($0, $1, $2, nil) }
            chatSession.onSendRecordingMediaWithAnalytics = { forwardStoryMedia($0, nil, $1, $2) }
            chatSession.onAttachFile = { [weak self] in self?.handleSelectStoryAttachments(exts: nil, asMedia: false, entry: .attachFile) }
            chatSession.onAttachPhotoOrVideo = { [weak self] type in
                let exts = type == .photo ? FeatureFilePanelsHooks.photoExts : (type == .video ? FeatureFilePanelsHooks.videoExts : FeatureFilePanelsHooks.mediaExts)
                self?.handleSelectStoryAttachments(exts: exts, asMedia: true, entry: .attachPhotoVideo)
            }
        }

        private func makeOpenChatAction() -> (PeerId, MessageId?, ChatInitialAction?) -> Void {
            return { [weak self, context] peerId, messageId, initial in
                let open: () -> Void = {
                    StoriesHooks.shared.openStoryChat(context, peerId, messageId, initial)
                    self?.requestClose()
                }
                guard let messageId else { open(); return }
                guard let playback = self?.playback else { return }
                _ = (playback.message(messageId) |> deliverOnMainQueue).startStandalone(next: { exists in
                    if exists { open() } else { self?.notice("messageNotExist") }
                })
            }
        }

        func openChat(_ peerId: PeerId, _ messageId: MessageId?, _ initial: ChatInitialAction?) {
            makeOpenChatAction()(peerId, messageId, initial)
        }

        private func makeOpenPeerInfoAction() -> (PeerId, NSView?) -> Void {
            let openChatAction = makeOpenChatAction()
            return { [weak self, context] peerId, view in
                guard peerId != context.peerId else {
                    func openOwnStories<C: AccountContextProtocol>(_ account: C) {
                        let list = PeerStoryListContext(account: account.account, peerId: account.peerId, isArchived: false, folderId: nil)
                        StoryMediaSession.push(context: account, peerId: account.peerId, listContext: list, standalone: true)
                    }
                    openOwnStories(context)
                    self?.requestClose()
                    return
                }
                let openForce: () -> Void = {
                    AppActions.perform(.storiesPushPeerInfoIfNeeded, context, peerId)
                    self?.requestClose()
                    LoomModals.closeAll(in: context.window)
                }
                guard let view, let event = Platform.current.input.nativeEvent else { openForce(); return }
                guard let playback = self?.playback else { return }
                _ = (playback.peer(peerId) |> deliverOnMainQueue).start(next: { [weak self, weak view] peer, about in
                    guard let view, let runtime = self?.hostScreen?.loomView?.runtime else { return }
                    runtime.set("avatarMenuRows", .null)
                    guard runtime.handle("planAvatarMenu", [.record([
                        "title": .string(peer._asPeer().displayTitle),
                        "username": peer.addressName.map(Value.string) ?? .null,
                        "about": .string(about),
                        "isChannel": .bool(peer._asPeer().isChannel),
                    ])]), let rows = runtime.value(of: "avatarMenuRows") else { return }
                    let items = LoomMenuHost.items(rows, custom: { fields in
                        guard fields["custom"]?.text == "avatar",
                              let item = AppActions.perform(.featureMakeGroupCallAvatarMenuItem, context, peer._asPeer()) ?? nil else { return [] }
                        return [item]
                    }) { action in
                        if action.text == "chat" { openChatAction(peerId, nil, nil) } else { openForce() }
                    }
                    LoomMenuHost.present(items, event: event, for: view, presentation: darkAppearance.colors)
                })
            }
        }

        func openPeerInfo(_ peerId: PeerId, _ view: NSView?) {
            makeOpenPeerInfoAction()(peerId, view)
        }

        private func makeCopyLinkAction() -> (StoryContentItem) -> Void {
            return { [weak self] story in
                guard let self, let playback = self.playback, let peerId = story.peerId, story.canCopyLink else { return }
                let id = story.storyItem.id
                let pending = self.menuProgress(id)
                self.storyMutation.runRequest(playback.link(peerId, id), progress: {
                    StoryMutation.tracking($0, pending: pending)
                }, next: { [weak self] link in
                    if let link {
                        Platform.current.pasteboard.copy(link)
                        self?.showTooltip(.notice("linkCopied"))
                    }
                }, failed: {}, completed: { _ in })
            }
        }

        func copyLink(_ story: StoryContentItem) {
            makeCopyLinkAction()(story)
        }

        func repost(_ story: StoryContentItem) {
            showStoryRepost(story, context: context)
        }

        private func makeShareAction() -> (StoryContentItem) -> Void {
            return { [weak self, context] story in
                if let peerId = story.peerId, story.sharable {
                    let media = TelegramMediaStory(storyId: .init(peerId: peerId, id: story.storyItem.id), isMention: false)
                    AppActions.perform(.storiesShowShareStory, context, (media, story.canCopyLink, .init(peerId: peerId, id: story.storyItem.id), { showStoryRepost(story, context: context) }, darkAppearance))
                } else {
                    self?.current?.showShareError()
                }
            }
        }

        func share(_ story: StoryContentItem) {
            makeShareAction()(story)
        }

        private func makeStatisticsAction() -> (StoryContentItem) -> Void {
            return { [weak self, context] story in
                if let peer = story.peer {
                    let origin = self?.chatSession.captureAnalyticsContext(inherited: nil, sourcePeerId: peer.id) ?? Analytics.shared.unresolvedContext()
                    FeatureNavigationAppActions.openStoryStatsObserved(context, story.storyItem, peer, analyticsContext: origin)
                }
                self?.requestClose()
            }
        }

        func showEmojiPanel(_ control: LoomPresentationHost) {
            if interactions.presentation.mediaCall != nil, let panel = entertainmentHost?.emojiController {
                LoomPopovers.show(panel, for: control, edge: .maxX, inset: NSMakePoint(80, 10))
            } else if let panel = entertainmentHost?.entertainmentController {
                LoomPopovers.show(panel, for: control, edge: .maxX, inset: NSMakePoint(38, 10))
            }
        }

        func makeLikeAction() -> (StoryReactionAction) -> Void {
            return { [weak self, context] reaction in
                switch reaction.item {
                case .builtin:
                    self?.current?.inputView?.like(reaction, resetIfNeeded: false)
                case let .custom(_, file):
                    if let file, file.isPremiumEmoji, !context.isPremium {
                        LoomAppUI.toast(L.emojiPack.premiumAlert, for: context.window, callback: { _ in
                            AppActions.perform(.featureShowPremiumBoarding, context, (context.window, .premiumStickers, false, darkAppearance, nil))
                        })
                    } else {
                        self?.current?.inputView?.like(reaction, resetIfNeeded: false)
                    }
                case .stars:
                    break
                }
            }
        }

        private func makeReactAction() -> (StoryReactionAction) -> Void {
            return { [weak self, weak interactions = self.interactions, context] reaction in
                guard let entryId = interactions?.presentation.entryId, let id = interactions?.presentation.storyId else { return }
                let analyticsContext = self?.captureStoryReplyContext(entryId) ?? Analytics.shared.unresolvedContext()
                let presentation = analyticsContext.beginPresentation()
                defer { presentation.end() }
                switch reaction.item {
                case let .builtin(value):
                    self?.handleSendText(input: .init(inputText: value.normalizedEmoji), peerId: entryId, id: id, source: .reaction(reaction), stars: nil, inheritedContext: analyticsContext)
                    self?.playReaction(reaction)
                case let .custom(fileId, file):
                    guard let file, let text = file.customEmojiText else { return }
                    if file.isPremiumEmoji, !context.isPremium {
                        let premiumAction = interactions?.captureReplyAction()
                        let premiumPresentation = analyticsContext.beginPresentation()
                        LoomAppUI.toast(L.emojiPack.premiumAlert, for: context.window, callback: { _ in
                            withExtendedLifetime(premiumPresentation) {
                                guard premiumAction?() == true else { return }
                                FeatureNavigationAppActions.showPremiumBoardingObserved(context, context.window, .premiumStickers, false, darkAppearance, analyticsContext: analyticsContext)
                            }
                        })
                    } else {
                        self?.handleSendText(input: .init(inputText: text, selectionRange: 0..<0, attributes: [.animated(0..<text.length, text, fileId, file, nil)]), peerId: entryId, id: id, source: .reaction(reaction), stars: nil, inheritedContext: analyticsContext)
                        self?.playReaction(reaction)
                    }
                case .stars:
                    break
                }
            }
        }

        func attachPhotoOrVideo(_ type: StoryAttachMediaType?) { chatSession.attachPhotoOrVideo(type) }
        func attachFile() { chatSession.attachFile() }
        func nextStory() { _ = hostScreen?.handle("advanceStory", [.bool(false)]) }
        func prevStory() { _ = hostScreen?.handle("advanceStory", [.bool(true)]) }
        func activateMediaArea(_ area: MediaArea) { current?.showMediaAreaViewer(area) }
        func deactivateMediaArea() { current?.hideMediaAreaViewer() }
        func showTooltipText(_ text: String, _ animation: String) { showTooltip(.tooltip(text, animation)) }
        func reportMessage() {}

        func sendMessage(_ peerId: PeerId, _ id: Int32) {
            handleSendText(input: interactions.presentation.input, peerId: peerId, id: id, source: .text, stars: interactions.presentation.messageStarPrice, inheritedContext: captureStoryReplyContext(peerId))
        }

        func toggleRecordType() {
            FastSettings.toggleRecordingState()
            interactions.update { $0.recordType = FastSettings.recordingState }
        }

        func markAsRead(_ peerId: PeerId, _ storyId: Int32) {
            if let peer = stories.stateValue?.slice?.mediaPeer, peer.id == peerId {
                Analytics.shared.send(AnalyticsEvents.storiesView(owner: peerId == context.peerId ? .self : .other, peerType: AnalyticsValues.PeerType(peer: peer._asPeer())))
            }
            stories.markAsSeen(id: .init(peerId: peerId, id: storyId))
        }

        func showViewers(_ story: StoryContentItem) {
            let openPeerInfoAction = makeOpenPeerInfoAction()
            if story.storyItem.views?.seenCount == 0 {
                showTooltip(.notice("noViews"))
            } else if let peerId = story.peer?.id, let list = storyViewList {
                LoomScreens.present("stories.viewers", context: context, native: ["list": list, "peerId": peerId, "story": story.storyItem,
                    "isChannel": story.peer?._asPeer().isChannel == true, "analyticsContext": captureStoryReplyContext(peerId)], onResult: { value in
                    if let id = value.asString.flatMap(Int64.init) { openPeerInfoAction(PeerId(id), nil) }
                })
            }
        }

        func startRecording(_ autohold: Bool) {
            guard context.peerId != interactions.presentation.entryId else { return }
            beginRecording(autohold: autohold, via: nil)
        }

        private func togglePinned(_ story: StoryContentItem) {
            guard !closed, let playback, let peerId = story.peerId, let peer = story.peer else { return }
            storyMutation.run(playback.pin(peerId, story.storyItem), pending: menuProgress(story.storyItem.id), failed: { [weak self] in self?.notice("error") }) { [weak self] _ in
                guard let self, !self.closed, let slice = self.stories.stateValue?.slice,
                      slice.peer.id == peerId, slice.item.storyItem.id == story.storyItem.id else { return }
                self.showTooltip(.pinned(peer._asPeer(), !story.storyItem.isPinned))
            }
        }

        func hashtag(_ string: String) { showSearch(.hashtag(nil, string)) }

        private func showSearch(_ source: SearchStoryListContext.Source) {
            let origin = chatSession.captureAnalyticsContext(inherited: nil, sourcePeerId: nil)
            LoomScreens.present("stories.search_results", context: context, native: [
                "source": source, "presentation": darkAppearance, "analytics": origin
            ])
        }

        func showFriendsTooltip(_ story: StoryContentItem) {
            guard let peer = story.peer?._asPeer() else { return }
            showTooltip(.privacy(peer, closeFriends: story.storyItem.isCloseFriends, contacts: story.storyItem.isContacts))
        }

        func invokeMediaArea(_ area: MediaArea) {
            switch area {
            case .venue: showSearch(.mediaArea(area))
            case let .channelMessage(_, messageId):
                openChat(messageId.peerId, messageId, nil)
                if messageId.namespace == Namespaces.Message.Cloud {
                    playback?.opened(messageId)
                }
            case let .link(_, url):
                let openChatAction = makeOpenChatAction()
                let openPeerInfoAction = makeOpenPeerInfoAction()
                if let link = AppActions.perform(.storiesMakeInAppLink, context, (url.nsstring, { peerId, toChat, messageId, initialAction in
                    if toChat { openChatAction(peerId, messageId, initialAction) } else { openPeerInfoAction(peerId, nil) }
                })) {
                    let previous = context.bindings.rootNavigation().controller
                    StoriesHooks.shared.executeInAppLink(link, { [weak self, weak previous] _ in
                        if let self, self.context.bindings.rootNavigation().controller != previous { self.requestClose() }
                    })
                }
            default:
                break
            }
        }

        func like(_ current: MessageReaction.Reaction?, _ state: StoryInteraction.State) {
            guard let peerId = state.entryId, let story = state.storyId,
                  let slice = stories.stateValue?.slice,
                  slice.peer.id == peerId, slice.item.storyItem.id == story else { return }
            if current != nil { Analytics.shared.send(AnalyticsEvents.storiesReact()) }
            playback?.react(peerId, slice.item.storyItem, current)
        }

        func showLikePanel(_ story: StoryContentItem) {
            guard let entryId = interactions.presentation.entryId else { return }
            let selectedItems = selectedStoryReactions(story.storyItem.myReaction)
            _ = storyReactions(context: context, peerId: entryId, react: makeLikeAction(), onClose: { [weak self] in self?.closeLikePanel() }, selectedItems: selectedItems).start(next: { [weak self] host in
                if let host { self?.showLikePanel(host.view) }
            })
        }

        func setupPrivacy(_ story: StoryContentItem) {
            LoomScreens.present("stories.privacy", context: context, native: ["presentation": darkAppearance, "reason": StoryPrivacyReason.settings(story)])
        }

        func loadForward(_ storyId: StoryId) -> Promise<EngineStoryItem?> {
            stories.stateValue?.slice?.forwardInfoStories[storyId] ?? .init(nil)
        }

        func openStory(_ storyId: StoryId) {
            let origin = chatSession.captureAnalyticsContext(inherited: nil, sourcePeerId: storyId.peerId)
            StoryViewerLoomLibrary.showSingleStory(context: context, storyId: storyId, initialId: nil, readGlobally: true, emptyCallback: nil, analyticsContext: origin, waiting: nil)
        }

        func setMessagePrice() {
            let p = interactions.presentation
            guard let story = stories.stateValue?.slice?.item else { return }
            LoomScreens.present("stories.live.starmessage", context: context, state: ["text": .string(p.input.inputText), "amount": .int(Int(p.messageStarPrice ?? 10)), "minimum": .int(Int(p.mediaCall?.sendPaidMessagesStars ?? 0))],
                native: ["peer": story.peer as Any, "entities": p.input.messageTextEntities(), "presentation": darkAppearance], onResult: { [weak self] result in
                    guard case let .record(fields) = result, fields["topUp"]?.isTruthy != true, let amount = fields["amount"]?.asInt else { return }
                    self?.interactions.update { $0.messageStarPrice = Int64(amount) }
                })
        }

        func resetMessagePrice() {
            interactions.update { $0.messageStarPrice = $0.mediaCall?.sendPaidMessagesStars }
        }

        func reactStars(_ fast: Bool) {
            let window = attachedWindow ?? context.window
            guard let peer = stories.stateValue?.slice?.peer,
                  let id = interactions.presentation.storyId else { return }
            let analyticsContext = captureStoryReplyContext(peer.id)
            let presentation = analyticsContext.beginPresentation()
            defer { presentation.end() }
            if fast {
                handleSendText(input: .init(inputText: ""), peerId: peer.id, id: id, source: .text, stars: 1, inheritedContext: analyticsContext)
            } else {
                let topPeers = interactions.presentation.mediaCall?.messages?.topStars ?? []
                let action = interactions.captureReplyAction()
                if let controller = LoomScreens.modal("stars.reaction", context: context, native: ["live": (peer, topPeers, { [weak self] (count: Int) in
                    guard action() else { return }
                    self?.handleSendText(input: .init(inputText: ""), peerId: peer.id, id: id, source: .text, stars: Int64(count), inheritedContext: analyticsContext)
                }), "presentation": darkAppearance]) {
                    controller.analyticsContext = analyticsContext
                    LoomScreens.present(controller, for: window)
                }
            }
        }

        func toggleMessages(_ lastMessageId: Int64?) {
            interactions.update { $0.lastHideMessageId = $0.lastHideMessageId != nil ? nil : lastMessageId }
        }

        func deleteMessage(_ message: GroupCallMessagesContext.Message, _ selfMessage: Bool) {
            guard let authorId = message.author?.id else { return }
            if !selfMessage, let environment = InputDataUIHooks.shared.loomEnvironment(darkAppearance) {
                let titles = [L.supergroup.deleteRestrictionBanUser, L.supergroup.deleteRestrictionReportSpam, L.supergroup.deleteRestrictionDeleteAllMessages]
                let state: [String: Value] = [
                    "promptTitle": .record(["text": .string(L.story.liveStreamDeleteMessage)]),
                    "button": .record(["title": .string(L.story.liveStreamProceed)]),
                    "heading": .string(L.story.liveStreamAdditionalActions),
                    "options": .list(titles.map { .record(["title": .string($0), "editable": .bool(true)]) }),
                    "selection": .list([.bool(false), .bool(false), .bool(false)]),
                ]
                LoomScreens.present("input.options", environment: environment, account: context, for: context.window, state: state, native: ["presentation": darkAppearance]) { [weak interactions = self.interactions] value in
                    guard let result = value.asList, result.count == 3 else { return }
                    interactions?.presentation.mediaCall?.call?.deleteMessage(id: message.id, authorId: authorId, reportSpam: result[1] == .bool(true), deleteAll: result[2] == .bool(true))
                }
            } else {
                interactions.presentation.mediaCall?.call?.deleteMessage(id: message.id, authorId: authorId, reportSpam: false, deleteAll: false)
            }
        }

        private func sendWithPaidStarsCheck(
            analyticsContext: AnalyticsContext,
            resolveOrigin: @escaping () -> AnalyticsContext?,
            enqueue: @escaping (AnalyticsContext) -> Void,
            purchase: @escaping (Int, AnalyticsContext) -> Void,
            onOpenConfirmation: () -> Void = {},
            onCancelConfirmation: (() -> Void)? = nil,
            onDismissConfirmation: @escaping () -> Void = {}
        ) {
            let context = self.context
            let chatSession = self.chatSession
            let invoke: () -> Void = {
                guard let origin = resolveOrigin() else { return }
                enqueue(origin)
            }
            guard let payStars = chatSession.sendPaidMessageStars, let peer = chatSession.peer, let starsState = chatSession.starsState else {
                invoke()
                return
            }
            let starsPrice = Int(payStars.value)
            let amount = L.star.listItemCount(starsPrice)
            let messagesCount = 1
            if !chatSession.alwaysPaidMessage {
                let messageCountText = L.chat.payStarsConfirmMessages(messagesCount)
                onOpenConfirmation()
                verifyChatSendPayment(for: context.window, header: L.chat.payStarsConfirmTitle, information: L.chat.payStarsConfirmText(peer.displayTitle, amount, amount, messageCountText), ok: L.chat.payStarsConfirmPay(messagesCount), option: L.chat.payStarsConfirmCheckbox, analyticsContext: analyticsContext, successHandler: { result in
                    guard let origin = resolveOrigin() else { return }
                    let presentation = origin.beginPresentation()
                    defer { presentation.end() }
                    if (context.starsContext.currentState?.balance.value ?? starsState.balance.value) >= starsPrice {
                        chatSession.setAlwaysPaidMessage(result == .thrid)
                        if result == .thrid { FastSettings.toggleCofirmPaid(peer.id, price: starsPrice) }
                        enqueue(origin)
                    } else {
                        purchase(starsPrice, origin)
                    }
                }, cancelHandler: {
                    guard let onCancelConfirmation, let origin = resolveOrigin() else { return }
                    let presentation = origin.beginPresentation()
                    defer { presentation.end() }
                    onCancelConfirmation()
                }, dismissed: onDismissConfirmation)
            } else if (context.starsContext.currentState?.balance.value ?? starsState.balance.value) >= starsPrice {
                invoke()
            } else if let origin = resolveOrigin() {
                purchase(starsPrice, origin)
            }
        }

        private func sendWithPaidReply(
            analyticsContext: AnalyticsContext,
            resolveOrigin: @escaping () -> AnalyticsContext?,
            enqueue: @escaping (AnalyticsContext) -> Void,
            onOpenConfirmation: () -> Void,
            onCancelConfirmation: @escaping () -> Void,
            onEnd: @escaping () -> Void
        ) {
            var awaitingTopUp = false
            sendWithPaidStarsCheck(
                analyticsContext: analyticsContext,
                resolveOrigin: resolveOrigin,
                enqueue: enqueue,
                purchase: { [weak self] price, origin in
                    guard let self else { onEnd(); return }
                    awaitingTopUp = true
                    self.purchaseStarsForReply(amount: Int64(price), origin: origin, cancelled: onEnd, send: enqueue)
                },
                onOpenConfirmation: onOpenConfirmation,
                onCancelConfirmation: onCancelConfirmation,
                onDismissConfirmation: { if !awaitingTopUp { onEnd() } }
            )
        }

        private func checkSendRateAndPermission(
            slice: StoryContentContextState.FocusedSlice?,
            permission: TelegramChatBannedRightsFlags,
            onSlowMode: () -> Void = {},
            onRestricted: () -> Void = {}
        ) -> Bool {
            if let timeout = interactions.presentation.slowMode?.timeout {
                onSlowMode()
                showTooltip(.countdown("slowMode", Int(timeout)))
                return false
            }
            if let restrictionText = permissionText(from: slice?.peer._asPeer(), for: permission), !canAvoidGroupRestrictions {
                onRestricted()
                showTooltip(.restricted(restrictionText))
                return false
            }
            return true
        }

        private func handleSendText(input: ChatTextInputState, peerId: PeerId, id: Int32, source: StoryTooltipSource, stars: Int64?, inheritedContext: AnalyticsContext) {
            let interactions = self.interactions
            guard !closed, !interactions.presentation.lock,
                  interactions.presentation.entryId == peerId, interactions.presentation.storyId == id else { return }
            let analyticsContext = chatSession.captureAnalyticsContext(inherited: inheritedContext, sourcePeerId: nil).restricting(peerId: peerId)
            let presentation = analyticsContext.beginPresentation()
            defer { presentation.end() }
            if let timeout = interactions.presentation.slowMode?.timeout {
                showTooltip(.countdown("slowMode", Int(timeout)))
                return
            }
            let slice = stories.stateValue?.slice
            guard slice?.peer.id == peerId else { return }
            if let restrictionText = permissionText(from: slice?.peer._asPeer(), for: .banSendText), !canAvoidGroupRestrictions {
                showTooltip(.restricted(restrictionText))
                return
            }
            let call = interactions.presentation.mediaCall?.call
            guard interactions.presentation.mediaCall == nil || call != nil else { return }
            let replyIsCurrent = interactions.captureReplyValidity()
            chatSession.invalidateDocumentPastes()
            let sendAction = chatSession.captureDeferredSendAction()
            let draftAction = chatSession.captureDeferredSendAction()
            let clearSubmittedDraft: Bool = {
                if case .text = source { return !input.inputText.isEmpty && input == interactions.presentation.input }
                return false
            }()
            let context = self.context
            let resolveOrigin: () -> AnalyticsContext? = { [weak self] in
                guard let self, !self.closed, replyIsCurrent(), sendAction.takeIfCurrent() else { return nil }
                return self.chatSession.captureAnalyticsContext(inherited: analyticsContext, sourcePeerId: nil).restricting(peerId: peerId)
            }
            let finish: (Bool) -> Void = { [weak self] stream in
                guard let self, !self.closed, replyIsCurrent() else { return }
                self.setLocked(false)
                if clearSubmittedDraft, draftAction.takeIfCurrent() {
                    self.interactions.clearInput()
                    if stream { self.current?.resetInputView() }
                }
                if !stream { self.showTooltip(source) }
            }
            let purchaseForLiveStream: (Int64?, AnalyticsContext) -> Void = { [context] amount, origin in
                let presentation = origin.beginPresentation()
                defer { presentation.end() }
                AppActions.perform(.featureShowStarsPurchase, context, (context.window, .stars, nil, amount, origin))
            }
            let enqueue: (AnalyticsContext) -> Void = { origin in
                let presentation = origin.beginPresentation()
                defer { presentation.end() }
                if let call {
                    if (interactions.presentation.myStars?.value ?? 0) < (stars ?? 0) {
                        purchaseForLiveStream(stars, origin)
                        return
                    }
                    interactions.update { $0.lock = true }
                    if input.inputText.isEmpty, let stars {
                        call.sendStars(amount: stars)
                    } else {
                        call.sendMessage(text: input.inputText, entities: input.messageTextEntities(), paidStars: stars)
                    }
                    finish(true)
                } else {
                    interactions.update { $0.lock = true }
                    _ = origin.preservingPresentation(Sender.enqueue(input: input, context: context, peerId: peerId, replyId: nil, threadId: nil, replyStoryId: .init(peerId: peerId, id: id), sendAsPeerId: nil, sendPaidMessageStars: slice?.additionalPeerData.paidMessage)).start(completed: {
                        finish(false)
                    })
                }
            }
            sendWithPaidStarsCheck(
                analyticsContext: analyticsContext,
                resolveOrigin: resolveOrigin,
                enqueue: enqueue,
                purchase: { [weak self] price, origin in
                    guard let self else { return }
                    if call != nil { purchaseForLiveStream(Int64(price), origin) }
                    else { self.purchaseStarsForReply(amount: Int64(price), origin: origin, send: enqueue) }
                }
            )
        }

        func storyContextMenu(_ story: StoryContentItem) -> StoryMenuPlan? {
            guard let peer = story.peer, let runtime = hostScreen?.loomView?.runtime else { return nil }
            let presentation = interactions.presentation
            let mine = peer.id == context.peerId
            let protected = story.storyItem.isForwardingDisabled
            let live = presentation.mediaCall != nil
            let resource = mine || (!protected && !live) ? StoryViewerLoomLibrary.saveableMediaFile(for: story.storyItem, isOwn: mine) : nil
            let highQuality = stories.stateValue?.slice?.additionalPeerData.preferHighQualityStories ?? false
            let channel = peer._asPeer() as? TelegramChannel
            let flags: [String: Value] = [
                "mine": .bool(mine), "copy": .bool(story.canCopyLink), "share": .bool(story.sharable),
                "stats": .bool(presentation.canViewStats), "live": .bool(live),
                "highQuality": .bool(highQuality), "protected": .bool(protected), "hasMedia": .bool(resource != nil),
                "service": .bool(peer.isService), "channel": .bool(channel != nil),
                "post": .bool(channel?.hasPermission(.postStories) == true), "pinned": .bool(story.storyItem.isPinned),
                "archived": .bool(peer._asPeer().storyArchived), "delete": .bool(channel?.hasPermission(.deleteStories) == true),
                "ownItem": .bool(story.storyItem.isMy),
            ]
            runtime.set("storyMenuRows", .null)
            guard runtime.handle("planStoryMenu", [.record(flags)]), let rows = runtime.value(of: "storyMenuRows"), !rows.isNull else { return nil }

            let copyLinkAction = makeCopyLinkAction()
            let shareAction = makeShareAction()
            let statisticsAction = makeStatisticsAction()
            return StoryMenuPlan(rows: rows) { [weak self, context] action in
                switch action {
                case "copyLink":
                    if !mine || self != nil { copyLinkAction(story) }
                case "share":
                    if !mine || self != nil { shareAction(story) }
                case "statistics": statisticsAction(story)
                case "quality":
                    _ = updateBaseAppSettingsInteractively(accountManager: context.sharedContext.accountManager) { $0.withUpdatedStoriesQuaility(!highQuality) }.startStandalone()
                    self?.notice(highQuality ? "qualityLowered" : "qualityRaised")
                case "premiumQuality":
                    AppActions.perform(.featureShowPremiumBoarding, context, (context.window, .storiesQuality, true, darkAppearance, nil))
                case "save":
                    guard let resource else { return }
                    if mine || context.isPremium { saveAs(resource, account: context.account) }
                    else { self?.showTooltip(.notice("saveToGalleryPremium")) }
                case "pin": self?.togglePinned(story)
                case "stealth":
                    if presentation.stealthMode.activeUntilTimestamp != nil {
                        if let timestamp = self?.interactions.presentation.stealthMode.activeUntilTimestamp {
                            self?.showTooltip(.countdown("stealthModeActive", Int(timestamp - context.timestamp)))
                        }
                    } else if let environment = InputDataUIHooks.shared.loomEnvironment(darkAppearance) {
                        LoomScreens.present("stories.stealthmode", environment: environment, account: context, for: context.window, onResult: { result in
                            guard result == .bool(true) else { return }
                            self?.playback?.stealth()
                            self?.showTooltip(.notice("stealthModeActivate"))
                        })
                    }
                case "archive", "unarchive":
                    let hide = action == "archive"
                    self?.playback?.archive(peer.id, hide)
                    self?.showTooltip(.notice(hide ? "archive" : "unarchive", argument: peer._asPeer().compactDisplayTitle))
                case "delete": self?.deleteStory(story)
                case "report": AppActions.perform(.featureReportContent, context, (.stories(peer.id, [story.storyItem.id]), L.report.complicatedStoryTitle))
                default: break
                }
            }
        }

        private func handleSendStoryFile(file: TelegramMediaFile, inheritedContext: AnalyticsContext?, stickerRequest: AnalyticsStickerSendRequest?) {
            guard !closed, let peerId = interactions.presentation.entryId, let id = interactions.presentation.storyId else {
                stickerRequest?.end()
                return
            }
            let analyticsContext = chatSession.peer.map {
                chatSession.captureAnalyticsContext(inherited: inheritedContext ?? Analytics.shared.unresolvedContext(), sourcePeerId: nil).restricting(peerId: $0.id).restricting(peerId: peerId)
            } ?? Analytics.shared.unresolvedContext()
            stickerRequest?.restrict(to: analyticsContext)
            let presentation = analyticsContext.beginPresentation()
            defer { presentation.end() }
            let slice = stories.stateValue?.slice
            if let timeout = interactions.presentation.slowMode?.timeout {
                stickerRequest?.fail(.slowMode)
                showTooltip(.countdown("slowMode", Int(timeout)))
                return
            }
            guard slice?.peer.id == peerId else { stickerRequest?.end(); return }
            if let restrictionText = permissionText(from: slice?.peer._asPeer(), for: .banSendFiles), !canAvoidGroupRestrictions {
                stickerRequest?.fail(.chatPermission)
                showTooltip(.restricted(restrictionText))
                return
            }
            let replyAction = interactions.captureReplyAction()
            let composerAction = chatSession.captureDeferredSendAction()
            let resolveOrigin: () -> AnalyticsContext? = { [weak self] in
                guard let self, !self.closed, replyAction(), composerAction.takeIfCurrent() else { stickerRequest?.end(); return nil }
                let origin = self.chatSession.captureAnalyticsContext(inherited: analyticsContext, sourcePeerId: nil).restricting(peerId: peerId)
                stickerRequest?.restrict(to: origin)
                return origin
            }
            let context = self.context
            let enqueue: (AnalyticsContext) -> Void = { [weak self, weak interactions = self.interactions] origin in
                let presentation = origin.beginPresentation()
                defer { presentation.end() }
                interactions?.update { $0.lock = true }
                let submission = stickerRequest?.commit(scheduled: false, silent: false)
                _ = origin.preservingPresentation(Sender.enqueue(media: file, context: context, peerId: peerId, replyId: nil, threadId: nil, replyStoryId: .init(peerId: peerId, id: id), sendPaidMessageStars: slice?.additionalPeerData.paidMessage, observedResult: { expectedCount, ids in
                    submission?.complete {
                        guard expectedCount == 1, ids.count == 1 else { return nil }
                        return ids[0] != nil ? .accepted : .terminalFailure(.enqueueRejected)
                    }
                })).start(completed: { [weak self] in
                    submission?.end()
                    interactions?.update { $0.lock = false }
                    self?.showTooltip(.media([file]))
                })
            }
            sendWithPaidReply(
                analyticsContext: analyticsContext,
                resolveOrigin: resolveOrigin,
                enqueue: enqueue,
                onOpenConfirmation: { stickerRequest?.step(.openConfirmation) },
                onCancelConfirmation: { stickerRequest?.step(.cancelConfirmation); stickerRequest?.cancel() },
                onEnd: { stickerRequest?.end() }
            )
        }

        private func handlePresentPreviewSender(urls: [URL], asMedia: Bool, caption: Updated_ChatTextInputState?, inheritedContext: AnalyticsContext?, journey: AnalyticsMediaJourney?) {
            guard !closed, let peerId = interactions.presentation.entryId, interactions.presentation.storyId != nil else {
                journey?.discard()
                return
            }
            let replyIsCurrent = interactions.captureReplyValidity()
            let analyticsContext = chatSession.captureAnalyticsContext(inherited: inheritedContext, sourcePeerId: nil).restricting(peerId: peerId)
            journey?.restrict(to: analyticsContext)
            let presentation = analyticsContext.beginPresentation()
            defer { presentation.end() }
            guard interactions.presentation.mediaCall == nil else { journey?.discard(); return }

            let updated: [URL] = urls.compactMap { url in
                if url.path.contains("/T/TemporaryItems/") {
                    let newUrl = URL(fileURLWithPath: NSTemporaryDirectory() + url.path.nsstring.lastPathComponent)
                    try? FileManager.default.moveItem(at: url, to: newUrl)
                    return FileManager.default.fileExists(atPath: newUrl.path) ? newUrl : nil
                }
                return FileManager.default.fileExists(atPath: url.path) ? url : nil
            }
            guard !updated.isEmpty else { journey?.fail(urls.isEmpty ? .emptySelection : .missingFiles); return }
            if updated.count < urls.count { journey?.blocked(.missingFiles) }
            journey?.selected(count: updated.count, mode: asMedia ? .media : .file)
            guard let controller = LoomScreens.modal("media.preview_sender", context: context, state: ["asMedia": .bool(asMedia), "storyAttachment": true],
                native: ["interaction": chatSession.underlyingObject, "urls": updated, "caption": caption as Any, "presentation": darkAppearance, "analyticsContext": analyticsContext]),
                  StoriesHooks.shared.bindPreviewSendValidation(controller, { [weak self] in self?.closed == false && replyIsCurrent() }) else { journey?.discard(); return }
            if let journey { StoriesHooks.shared.attachPreviewJourney(controller, journey) }
            LoomScreens.present(controller, for: context.window)
        }

        private func handleSendMediasWithAnalytics(
            medias: [Media], caption: ChatTextInputState, isCollage: Bool, additionText: ChatTextInputState?,
            silent: Bool, atDate: Date?, isSpoiler: Bool, messageEffect: AvailableMessageEffects.MessageEffect?,
            leadingText: Bool, submission: AnalyticsMediaSubmission?, part: Int, spoilerIndices: Set<Int>
        ) {
            guard !closed, let peerId = interactions.presentation.entryId, let id = interactions.presentation.storyId else {
                submission?.discard()
                return
            }
            let analyticsContext = chatSession.captureAnalyticsContext(inherited: submission?.context ?? Analytics.shared.unresolvedContext(), sourcePeerId: nil).restricting(peerId: peerId)
            submission?.restrict(to: analyticsContext)
            let presentation = analyticsContext.beginPresentation()
            defer { presentation.end() }
            let slice = stories.stateValue?.slice
            guard !medias.isEmpty else { submission?.discard(); return }
            guard checkSendRateAndPermission(slice: slice, permission: .banSendMedia, onSlowMode: { submission?.discard() }, onRestricted: { submission?.discard() }) else { return }
            guard slice?.peer.id == peerId else { submission?.discard(); return }
            setLocked(true)
            let resultGroup = submission?.group(part: part, count: 1)
            _ = analyticsContext.preservingPresentation(Sender.enqueue(media: medias, caption: caption, context: context, peerId: peerId, replyId: nil, threadId: nil, replyStoryId: .init(peerId: peerId, id: id), isCollage: isCollage, additionText: additionText, silent: silent, atDate: atDate, isSpoiler: isSpoiler, messageEffect: messageEffect, leadingText: leadingText, sendPaidMessageStars: slice?.additionalPeerData.paidMessage, spoilerIndices: spoilerIndices, observedResult: { expectedCount, ids in
                resultGroup?.complete(index: 0, buildResult: {
                    guard expectedCount > 0, ids.count == expectedCount else { return nil }
                    let acceptedCount = ids.compactMap { $0 }.count
                    return acceptedCount == expectedCount ? .accepted : (acceptedCount == 0 ? .rejected : .partiallyAccepted)
                })
            })).start(completed: { [weak self, weak interactions = self.interactions] in
                resultGroup?.end()
                interactions?.update { $0.lock = false }
                self?.showTooltip(.media(medias))
            })
        }

        private func handleSendStoryMedia(container: [MediaSenderContainer], journey: AnalyticsMediaJourney?, inheritedContext: AnalyticsContext?, recordingRequest: AnalyticsRecordingRequest?) {
            journey?.discard()
            let analyticsContext: AnalyticsContext = {
                guard let peer = chatSession.peer, let peerId = interactions.presentation.entryId else { return Analytics.shared.unresolvedContext() }
                return chatSession.captureAnalyticsContext(inherited: inheritedContext ?? Analytics.shared.unresolvedContext(), sourcePeerId: nil).restricting(peerId: peer.id).restricting(peerId: peerId)
            }()
            recordingRequest?.restrict(to: analyticsContext)
            let sendPresentation = analyticsContext.beginPresentation()
            defer { sendPresentation.end() }
            guard !container.isEmpty else { recordingRequest?.fail(.preparation); return }
            let slice = stories.stateValue?.slice
            guard checkSendRateAndPermission(slice: slice, permission: .banSendMedia, onSlowMode: { recordingRequest?.fail(.slowMode) }, onRestricted: { recordingRequest?.fail(.chatPermission) }) else { return }
            guard !closed, let peerId = interactions.presentation.entryId, let id = interactions.presentation.storyId, slice?.peer.id == peerId else {
                recordingRequest?.end()
                return
            }
            let replyAction = interactions.captureReplyAction()
            let deferredAction = chatSession.captureDeferredSendAction()
            let resolveSendContext: () -> AnalyticsContext? = { [weak self] in
                guard let self, !self.closed, replyAction(), deferredAction.takeIfCurrent() else { recordingRequest?.end(); return nil }
                let origin = self.chatSession.captureAnalyticsContext(inherited: analyticsContext, sourcePeerId: nil).restricting(peerId: peerId)
                recordingRequest?.restrict(to: origin)
                return origin
            }
            let context = self.context
            let enqueue: (AnalyticsContext) -> Void = { [weak self, weak interactions = self.interactions] sendContext in
                let presentation = sendContext.beginPresentation()
                defer { presentation.end() }
                interactions?.update { $0.lock = true }
                let send = sendContext.preservingPresentation(Sender.enqueue(media: container, context: context, peerId: peerId, replyId: nil, threadId: nil, replyStoryId: .init(peerId: peerId, id: id), sendPaidMessageStars: slice?.additionalPeerData.paidMessage))
                let recordingSubmission = recordingRequest?.commit(scheduled: false)
                _ = send.start(next: { ids in
                    recordingSubmission?.complete {
                        guard container.count == 1, ids.count == 1 else { return nil }
                        return ids[0] != nil
                    }
                }, completed: { [weak self] in
                    recordingSubmission?.end()
                    interactions?.update { $0.lock = false }
                    self?.showTooltip(.media([]))
                })
            }
            sendWithPaidReply(
                analyticsContext: analyticsContext,
                resolveOrigin: resolveSendContext,
                enqueue: enqueue,
                onOpenConfirmation: { recordingRequest?.step(.openConfirmation) },
                onCancelConfirmation: { recordingRequest?.step(.cancelConfirmation); recordingRequest?.cancel() },
                onEnd: { recordingRequest?.end() }
            )
        }

        private func handleSelectStoryAttachments(
            exts: [String]?,
            asMedia: Bool,
            entry: AnalyticsMediaJourney.Spec.EntryPoint
        ) {
            let context = self.context
            let chatSession = self.chatSession
            guard !self.closed,
                  let peerId = self.interactions.presentation.entryId,
                  self.interactions.presentation.mediaCall == nil else { return }
            let analyticsContext = chatSession.peer.map { chatSession.captureAnalyticsContext(inherited: nil, sourcePeerId: $0.id).restricting(peerId: peerId) } ?? Analytics.shared.unresolvedContext()
            let journey = chatSession.makeMediaAnalyticsJourney(context: analyticsContext, entry: entry, mode: asMedia ? .media : .file)
            let replyAction = self.interactions.captureReplyAction()
            let composerAction = chatSession.captureDeferredSendAction()
            var resolved = false
            let takeSelection: () -> Bool = { [weak self] in
                guard !resolved else { return false }
                resolved = true
                guard let self, !self.closed, replyAction(), composerAction.takeIfCurrent() else {
                    journey?.discard()
                    return false
                }
                return true
            }
            FeatureFilePanelsHooks.filePanel(with: exts, canChooseDirectories: true, for: context.window, appearance: darkAppearance.appearance, analyticsContext: analyticsContext, cancelled: {
                guard takeSelection() else { return }
                let origin = chatSession.captureAnalyticsContext(inherited: analyticsContext, sourcePeerId: nil).restricting(peerId: peerId)
                journey?.restrict(to: origin)
                journey?.cancel()
            }, completion: { result in
                guard let result else {
                    if takeSelection() { journey?.discard() }
                    return
                }
                guard takeSelection() else { return }
                let origin = chatSession.captureAnalyticsContext(inherited: analyticsContext, sourcePeerId: nil).restricting(peerId: peerId)
                journey?.restrict(to: origin)
                let presentation = origin.beginPresentation()
                defer { presentation.end() }
                guard !result.isEmpty else {
                    journey?.fail(.emptySelection)
                    return
                }
                var rejectedSize: Int64?
                let accepted = result.filter { path in
                    guard let size = fileSize(path) else { return false }
                    let allowed = AppActions.perform(.featureFileSizeLimitExceed, context, size) ?? true
                    if !allowed { rejectedSize = size }
                    return allowed
                }
                if accepted.isEmpty {
                    journey?.fail(rejectedSize == nil ? .fileUnavailable : .sizeLimit)
                    AppActions.perform(.featureShowFileLimit, context, rejectedSize)
                } else {
                    if accepted.count < result.count { journey?.blocked(rejectedSize == nil ? .fileUnavailable : .sizeLimit) }
                    chatSession.showPreviewSender(accepted.map(URL.init(fileURLWithPath:)), asMedia: asMedia, caption: nil, analyticsContext: origin, journey: journey)
                }
            })
        }
    }
}

private final class StoryViewerReactionsControl: StoryHostedView<NSView>, LoomNativeMotionControl {
    private let host: any StoryReactionsListHost
    init(host: any StoryReactionsListHost) { self.host = host; super.init(view: host.view) }
    func invokeFirst() { host.invokeFirst() }
    var appearanceSpringPivot: CGPoint? { CGPoint(x: floorToScreenPixels(view.bounds.width / 2), y: floorToScreenPixels(view.bounds.height / 2)) }
    func move(to frame: CGRect, curve: LoomCurve?) { view.frame = frame }
}
