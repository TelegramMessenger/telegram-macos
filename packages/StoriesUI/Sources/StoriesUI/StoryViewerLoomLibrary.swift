import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import ColorPalette
import InAppSettings
import FoundationUtils
import AlertsUI
import AvatarUI
import ChatHistoryModel
import ChatUI
import EntertainmentUI
import FilePanels
import InputDataUI
import InputTextView
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import MediaRecorderUI
import SceneEffects
import ShortPeerRow
import StarsUI
import TelegramCallsCore
import TelegramContext
import DiceCache
import InlineStickers
import Reactions
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import MessageUtils
import Strings
import ThemeSettings
import LocalAnimations
import InputView
import ChatModeTypes
import InlineStickerLayer
import AppAnalytics

struct StoryReactionAction {
    let item: UpdateMessageReaction
    let fromRect: CGRect?
}

private let storedTheme = StoriesHooks.shared.generateTheme(nightAccentPalette, nil, false, 13, .init())

public var darkAppearance: TelegramPresentationTheme {
    if theme.colors.isDark {
        return theme
    } else {
        return storedTheme
    }
}

final class StoryInteraction {
    struct State: Equatable {
        struct StreamCall: Equatable {
            static func == (lhs: StoryInteraction.State.StreamCall, rhs: StoryInteraction.State.StreamCall) -> Bool {
                return lhs.call?.internalId == rhs.call?.internalId && lhs.members == rhs.members && lhs.state == rhs.state && lhs.messages == rhs.messages
            }

            var call: PresentationGroupCall?
            var members: PresentationGroupCallMembers?
            var state: PresentationGroupCallState?
            var messages: GroupCallMessagesContext.State?

            var test: Bool = false

            var inputEnabled: Bool {
                return state?.messagesEnabled?.isEnabled == true || state?.messagesEnabled?.canChange == true
            }

            var sendPaidMessagesStars: Int64? {
                if test, state?.messagesEnabled?.sendPaidMessagesStars == nil {
                    return 35
                } else {
                    return state?.messagesEnabled?.sendPaidMessagesStars
                }
            }
        }

        var inputs: [PeerId: ChatTextInputState] = [:]

        var input: ChatTextInputState {
            if let entryId = entryId {
                if let input = inputs[entryId] {
                    return input
                }
            }
            return ChatTextInputState()
        }

        func findInput(_ entryId: PeerId?) -> ChatTextInputState {
            if let entryId = entryId {
                if let input = inputs[entryId] {
                    return input
                }
            }
            return ChatTextInputState()
        }

        var mouseDown: Bool = false
        var longDown: Bool = false

        var inputInFocus: Bool = false
        var hasPopover: Bool = false
        var hasMenu: Bool = false
        var hasModal: Bool = false
        var windowIsKey: Bool = false
        var _inTransition: Bool = false
        var lock: Bool = false
        var isRecording: Bool = false
        var hasReactions: Bool = false
        var hasLikePanel: Bool = false
        var isSpacePaused: Bool = false
        var readingText: Bool = false
        var magnified: Bool = false
        var isMuted: Bool = false
        var storyId: Int32? = nil
        var entryId: PeerId? = nil
        var closed: Bool = false

        var lastHideMessageId: Int64? = nil

        var max_input: Int {
            if let _ = mediaCall {
                if let messageStarPrice {
                    let config = getEffectiveStarConfig(for: messageStarPrice)
                    return config.length
                } else {
                    return 30
                }
            } else {
                return 100000
            }
        }

        var max_emoji: Int {
            if let _ = mediaCall {
                if let messageStarPrice {
                    let config = getEffectiveStarConfig(for: messageStarPrice)
                    return config.emojis
                } else {
                    return 0
                }
            } else {
                return 100000
            }
        }

        var messageStarPrice: Int64? = nil

        var volume: Float = FastSettings.volumeStoryRate

        var isSeeking = false

        var wideInput: Bool {
            let accept = self.entryId?.namespace == Namespaces.Peer.CloudUser || self.entryId?.namespace == Namespaces.Peer.CloudChannel
            return (inputInFocus || hasPopover) && accept
        }

        var isAreaActivated: Bool = false

        var canRecordVoice: Bool = true
        var isProfileIntended: Bool = false
        var emojiState: EntertainmentState = FastSettings.entertainmentState
        var inputRecording: ChatRecordingState?
        var recordType: RecordingStateSettings = FastSettings.recordingState
        var stealthMode: Stories.StealthModeState = .init(activeUntilTimestamp: nil, cooldownUntilTimestamp: nil)
        var slowMode: SlowMode?
        var canViewStats: Bool = false
        var reactions: AvailableReactions?
        var mediaCall: StreamCall?
        var myStars: StarsAmount? = nil

        var isPaused: Bool {
            return mouseDown || inputInFocus || hasPopover || hasModal || !windowIsKey || inTransition || isRecording || hasMenu || hasReactions || isSpacePaused || readingText || inputRecording != nil || lock || closed || magnified || longDown || isAreaActivated || hasLikePanel || isSeeking
        }

        var inTransition: Bool {
            return _inTransition || lock
        }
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
        let journey = AnalyticsRecordingJourney(context: analyticsContext, kind: self.presentation.recordType == .voice ? .voice : .video, surface: .storyReply, initialMode: autohold ? .locked : .hold, via: via)
        let state: ChatRecordingState
        if self.presentation.recordType == .voice {
            state = ChatRecordingAudioState(context: context, liveUpload: false, autohold: autohold)
            state.inheritAnalyticsContext(analyticsContext)
            state.analyticsRecordingJourney = journey
            state.start()
        } else {
            let videoState = ChatRecordingVideoState(context: context, liveUpload: false, autohold: autohold)
            state = videoState
            state.inheritAnalyticsContext(analyticsContext)
            state.analyticsRecordingJourney = journey
            guard let controller = VideoRecorderModalController(context: context, state: videoState, sendMedia: { medias in
                sendMedia(medias)
            }, sendRecordedMedia: sendRecordingMedia, resetState: { [weak self] in
                self?.resetRecording()
            }) else { return }
            showModal(with: controller, for: context.window)
        }

        self.update { current in
            var current = current
            current.inputRecording = state
            return current
        }
    }

    func update(animated: Bool = true, _ f: (State) -> State) {
        let oldValue = self.presentation
        self.presentation = f(presentation)
        if oldValue.entryId != presentation.entryId || oldValue.storyId != presentation.storyId || oldValue.closed != presentation.closed || (oldValue.mediaCall != nil) != (presentation.mediaCall != nil) || oldValue.mediaCall?.call?.internalId != presentation.mediaCall?.call?.internalId {
            replyActionRevision = UUID()
        }
        if oldValue != presentation {
            presentationPromise.set(.init(value: presentation, animated: animated))
        }
    }

    func activateArea() {
    }

    func deactivateArea() {
    }

    func updateMagnify(_ value: CGFloat) {
        self.update { current in
            var current = current
            current.magnified = value != 1.0
            return current
        }
    }

    func toggleMuted() {
        self.update { current in
            var current = current
            current.isMuted = !current.isMuted
            current.volume = current.isMuted ? 0 : 1
            return current
        }
        FastSettings.storyIsMuted = self.presentation.isMuted
        FastSettings.setStoryVolumeRate(self.presentation.volume)
    }

    func setVolume(_ volume: Float) {
        self.update { current in
            var current = current
            current.volume = volume
            current.isMuted = current.volume == 0
            return current
        }
        FastSettings.storyIsMuted = self.presentation.isMuted
        FastSettings.setStoryVolumeRate(self.presentation.volume)
    }

    func flushPauses() {
        self.update { current in
            var current = current
            current.isSpacePaused = false
            return current
        }
    }

    func canBeMuted(_ story: EngineStoryItem) -> Bool {
        return story.media._asMedia() is TelegramMediaFile
    }

    func hasNoSound(_ story: EngineStoryItem) -> Bool {
        if let media = story.media._asMedia() as? TelegramMediaFile {
            return media.hasNoSound
        }
        return true
    }

    func updateInput(with text: String, resetFocus: Bool = false) {
        let state = ChatTextInputState(inputText: text, selectionRange: text.length ..< text.length, attributes: [])
        self.update { current in
            var current = current
            if let entryId = current.entryId {
                current.inputs[entryId] = state
            }
            if resetFocus {
                current.inputInFocus = false
            }
            current.lastHideMessageId = nil
            current.messageStarPrice = current.mediaCall?.sendPaidMessagesStars
            return current
        }
    }

    func appendText(_ text: NSAttributedString, selectedRange: Range<Int>? = nil) -> Range<Int> {
        var selectedRange = selectedRange ?? presentation.input.selectionRange
        let inputText = presentation.input.attributedString().mutableCopy() as! NSMutableAttributedString

        if selectedRange.upperBound - selectedRange.lowerBound > 0 {
            inputText.replaceCharacters(in: NSMakeRange(selectedRange.lowerBound, selectedRange.upperBound - selectedRange.lowerBound), with: text)
            selectedRange = selectedRange.lowerBound ..< selectedRange.lowerBound
        } else {
            inputText.insert(text, at: selectedRange.lowerBound)
        }

        let nRange: Range<Int> = selectedRange.lowerBound + text.length ..< selectedRange.lowerBound + text.length
        let state = ChatTextInputState(inputText: inputText.string, selectionRange: nRange, attributes: chatTextAttributes(from: inputText))
        self.update { current in
            var current = current
            if let entryId = current.entryId {
                current.inputs[entryId] = state
            }
            return current
        }

        return selectedRange.lowerBound ..< selectedRange.lowerBound + text.length
    }

    func resetRecording() {
        update { current in
            var current = current
            current.inputRecording = nil
            return current
        }
    }
}

final class StoryArguments {
    let context: any AccountContextProtocol
    let interaction: StoryInteraction
    let chatInteraction: ChatInteraction
    let showEmojiPanel: (Control) -> Void
    let showReactionsPanel: () -> Void
    let showLikePanel: (Control, StoryContentItem) -> Void
    let react: (StoryReactionAction) -> Void
    let likeAction: (StoryReactionAction) -> Void
    let attachPhotoOrVideo: (ChatInteraction.AttachMediaType?) -> Void
    let attachFile: () -> Void
    let nextStory: () -> Void
    let prevStory: () -> Void
    let close: () -> Void
    let openPeerInfo: (PeerId, NSView?) -> Void
    let openChat: (PeerId, MessageId?, ChatInitialAction?) -> Void
    let sendMessage: (PeerId, Int32) -> Void
    let toggleRecordType: () -> Void
    let deleteStory: (StoryContentItem) -> Void
    let markAsRead: (PeerId, Int32) -> Void
    let showViewers: (StoryContentItem) -> Void
    let share: (StoryContentItem) -> Void
    let repost: (StoryContentItem) -> Void
    let copyLink: (StoryContentItem) -> Void
    let startRecording: (Bool) -> Void
    let togglePinned: (StoryContentItem) -> Void
    let hashtag: (String) -> Void
    let toggleHide: (Peer, Bool) -> Void
    let showFriendsTooltip: (Control, StoryContentItem) -> Void
    let showTooltipText: (String, MenuAnimation) -> Void
    let storyContextMenu: (StoryContentItem) -> ContextMenu?
    let activateMediaArea: (MediaArea) -> Void
    let deactivateMediaArea: (MediaArea) -> Void
    let invokeMediaArea: (MediaArea) -> Void
    let like: (MessageReaction.Reaction?, StoryInteraction.State) -> Void
    let setupPrivacy: (StoryContentItem) -> Void
    let loadForward: (StoryId) -> Promise<EngineStoryItem?>
    let openStory: (StoryId) -> Void
    let setMessagePrice: () -> Void
    let resetMessagePrice: () -> Void
    let reactStars: (Bool) -> Void
    let toggleMessages: (Int64?) -> Void
    let reportMessage: (GroupCallMessagesContext.Message) -> Void
    let deleteMessage: (GroupCallMessagesContext.Message, Bool) -> Void

    init(context: any AccountContextProtocol, interaction: StoryInteraction, chatInteraction: ChatInteraction, showEmojiPanel: @escaping (Control) -> Void, showReactionsPanel: @escaping () -> Void, react: @escaping (StoryReactionAction) -> Void, likeAction: @escaping (StoryReactionAction) -> Void, attachPhotoOrVideo: @escaping (ChatInteraction.AttachMediaType?) -> Void, attachFile: @escaping () -> Void, nextStory: @escaping () -> Void, prevStory: @escaping () -> Void, close: @escaping () -> Void, openPeerInfo: @escaping (PeerId, NSView?) -> Void, openChat: @escaping (PeerId, MessageId?, ChatInitialAction?) -> Void, sendMessage: @escaping (PeerId, Int32) -> Void, toggleRecordType: @escaping () -> Void, deleteStory: @escaping (StoryContentItem) -> Void, markAsRead: @escaping (PeerId, Int32) -> Void, showViewers: @escaping (StoryContentItem) -> Void, share: @escaping (StoryContentItem) -> Void, repost: @escaping (StoryContentItem) -> Void, copyLink: @escaping (StoryContentItem) -> Void, startRecording: @escaping (Bool) -> Void, togglePinned: @escaping (StoryContentItem) -> Void, hashtag: @escaping (String) -> Void, toggleHide: @escaping (Peer, Bool) -> Void, showFriendsTooltip: @escaping (Control, StoryContentItem) -> Void, showTooltipText: @escaping (String, MenuAnimation) -> Void, storyContextMenu: @escaping (StoryContentItem) -> ContextMenu?, activateMediaArea: @escaping (MediaArea) -> Void, deactivateMediaArea: @escaping (MediaArea) -> Void, invokeMediaArea: @escaping (MediaArea) -> Void, like: @escaping (MessageReaction.Reaction?, StoryInteraction.State) -> Void, showLikePanel: @escaping (Control, StoryContentItem) -> Void, setupPrivacy: @escaping (StoryContentItem) -> Void, loadForward: @escaping (StoryId) -> Promise<EngineStoryItem?>, openStory: @escaping (StoryId) -> Void, setMessagePrice: @escaping () -> Void, resetMessagePrice: @escaping () -> Void, reactStars: @escaping (Bool) -> Void, toggleMessages: @escaping (Int64?) -> Void, reportMessage: @escaping (GroupCallMessagesContext.Message) -> Void, deleteMessage: @escaping (GroupCallMessagesContext.Message, Bool) -> Void) {
        self.context = context
        self.interaction = interaction
        self.chatInteraction = chatInteraction
        self.showEmojiPanel = showEmojiPanel
        self.showReactionsPanel = showReactionsPanel
        self.attachPhotoOrVideo = attachPhotoOrVideo
        self.attachFile = attachFile
        self.nextStory = nextStory
        self.prevStory = prevStory
        self.close = close
        self.openPeerInfo = openPeerInfo
        self.openChat = openChat
        self.sendMessage = sendMessage
        self.toggleRecordType = toggleRecordType
        self.deleteStory = deleteStory
        self.markAsRead = markAsRead
        self.showViewers = showViewers
        self.share = share
        self.repost = repost
        self.copyLink = copyLink
        self.startRecording = startRecording
        self.togglePinned = togglePinned
        self.hashtag = hashtag
        self.toggleHide = toggleHide
        self.showFriendsTooltip = showFriendsTooltip
        self.showTooltipText = showTooltipText
        self.react = react
        self.likeAction = likeAction
        self.storyContextMenu = storyContextMenu
        self.activateMediaArea = activateMediaArea
        self.deactivateMediaArea = deactivateMediaArea
        self.invokeMediaArea = invokeMediaArea
        self.like = like
        self.showLikePanel = showLikePanel
        self.setupPrivacy = setupPrivacy
        self.loadForward = loadForward
        self.openStory = openStory
        self.setMessagePrice = setMessagePrice
        self.resetMessagePrice = resetMessagePrice
        self.reactStars = reactStars
        self.toggleMessages = toggleMessages
        self.reportMessage = reportMessage
        self.deleteMessage = deleteMessage
    }

    func longDown() {
        self.interaction.update { current in
            var current = current
            current.longDown = true
            return current
        }
    }

    func down() {
        self.interaction.update { current in
            var current = current
            current.mouseDown = true
            return current
        }
    }

    func up() {
        self.interaction.update { current in
            var current = current
            current.mouseDown = false
            current.longDown = false
            return current
        }
    }

    func inputFocus() {
        self.interaction.update { current in
            var current = current
            current.inputInFocus = true
            current.isSpacePaused = true
            current.readingText = false
            return current
        }
    }

    func inputUnfocus() {
        self.interaction.update { current in
            var current = current
            current.inputInFocus = false
            current.isSpacePaused = false
            return current
        }
    }
}

private let next_chevron_hover = TelegramThemeHooks.shared.image(.iconStoryChevron).precomposed(NSColor.white.withAlphaComponent(1))
private let prev_chevron_hover = TelegramThemeHooks.shared.image(.iconStoryChevron).precomposed(NSColor.white.withAlphaComponent(1), flipHorizontal: true)
private let close_image = TelegramThemeHooks.shared.image(.iconStoryClose).precomposed(NSColor.white.withAlphaComponent(0.53))
private let close_image_hover = TelegramThemeHooks.shared.image(.iconStoryClose).precomposed(NSColor.white.withAlphaComponent(1))

func storyReactionsWindow(context: any AccountContextProtocol, peerId: PeerId, react: @escaping (StoryReactionAction) -> Void, onClose: @escaping () -> Void, selectedItems: [EmojiesSectionRowItem.SelectedItem]) -> Signal<Window?, NoError> {
    return storyReactionsValues(context: context, peerId: peerId, react: react, onClose: onClose, name: "reactions", selectedItems: selectedItems) |> map { value in
        if let (panel, view) = value {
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
        } else {
            return nil
        }
    }
}

private func storyReactions(context: any AccountContextProtocol, peerId: PeerId, react: @escaping (StoryReactionAction) -> Void, onClose: @escaping () -> Void, selectedItems: [EmojiesSectionRowItem.SelectedItem] = []) -> Signal<NSView?, NoError> {
    return storyReactionsValues(context: context, peerId: peerId, react: react, onClose: onClose, selectedItems: selectedItems) |> map { $0?.1 }
}

private func storyReactionsValues(context: any AccountContextProtocol, peerId: PeerId, react: @escaping (StoryReactionAction) -> Void, onClose: @escaping () -> Void, name: String = "", selectedItems: [EmojiesSectionRowItem.SelectedItem] = []) -> Signal<(Window, NSView)?, NoError> {
    let builtin = context.reactions.stateValue
    let peerAllowed: Signal<PeerAllowedReactions?, NoError> = getCachedDataView(peerId: peerId, postbox: context.account.postbox)
    |> map { cachedData in
        if let cachedData = cachedData as? CachedGroupData {
            return cachedData.reactionSettings.knownValue?.allowedReactions
        } else if let cachedData = cachedData as? CachedChannelData {
            return cachedData.reactionSettings.knownValue?.allowedReactions
        } else {
            return nil
        }
    }
    |> take(1)

    let reactions: Signal<[RecentReactionItem], NoError> = context.diceCache.emojies_reactions(100) |> map { view in
        var topReactionsView: OrderedItemListView?
        for orderedView in view.orderedItemListsViews {
            if orderedView.collectionId == Namespaces.OrderedItemList.CloudTopReactions {
                topReactionsView = orderedView
            }
        }
        var topReactionsItems: [RecentReactionItem] = []
        if let topReactionsView = topReactionsView {
            for item in topReactionsView.items {
                guard let item = item.contents.get(RecentReactionItem.self) else {
                    continue
                }
                topReactionsItems.append(item)
            }
        }
        return topReactionsItems.filter { value in
            if context.isPremium {
                return true
            } else {
                if case .custom = value.content {
                    return false
                } else {
                    return true
                }
            }
        }
    }

    let signal = combineLatest(queue: .mainQueue(), builtin, peerAllowed, reactions)
    |> take(1)

    return signal |> map { builtin, _, reactions in
        let enabled = builtin?.enabled ?? []
        let accessToAll = true

        var available: [ContextReaction] = reactions.compactMap { value in
            switch value.content {
            case let .builtin(emoji):
                if let generic = enabled.first(where: { $0.value.string == emoji }) {
                    return .builtin(value: generic.value, staticFile: generic.staticIcon._parse(), selectFile: generic.selectAnimation._parse(), appearFile: generic.appearAnimation._parse(), isSelected: selectedItems.contains(where: { $0.source == .builtin(emoji) }))
                } else {
                    return nil
                }
            case let .custom(file):
                return .custom(value: .custom(file._parse().fileId.id), fileId: file._parse().fileId.id, file._parse(), isSelected: selectedItems.contains(where: { $0.source == .custom(file._parse().fileId.id) }))
            case .stars:
                return nil
            }
        }

        guard !available.isEmpty else {
            return nil
        }

        if accessToAll {
            available = Array(available.prefix(7))
        }

        let width = ContextAddReactionsListView.width(for: available.count, maxCount: 7, allowToAll: accessToAll)
        let rect = NSMakeRect(0, 0, width + 20 + (accessToAll ? 0 : 20), 40 + 20)
        let panel = MenuPanelWindow(contentRect: rect, styleMask: [.fullSizeContentView], backing: .buffered, defer: false)

        let reveal: ((NSView & StickerFramesCollector) -> Void)? = { view in
            let window = ReactionsWindowController(context, peerId: peerId, selectedItems: selectedItems, react: { sticker, fromRect in
                let value: UpdateMessageReaction
                if let bundle = sticker.file._parse().stickerText {
                    value = .builtin(bundle)
                } else {
                    value = .custom(fileId: sticker.file._parse().fileId.id, file: sticker.file._parse())
                }
                react(.init(item: value, fromRect: fromRect))
                onClose()
            }, onClose: onClose, presentation: darkAppearance, name: name)
            window.show(view)
        }

        let view = ContextAddReactionsListView(frame: rect, context: context, list: available, add: { value, _, fromRect in
            onClose()
            react(.init(item: value.toUpdate(), fromRect: fromRect))
        }, radiusLayer: nil, revealReactions: reveal, presentation: darkAppearance, hasBubble: false, aboveText: nil)

        return (panel, view)
    } |> deliverOnMainQueue
}

enum StoryTooltipKind: String {
    case reactionSent, stickerSent, gifSent, videoSent, audioSent, mediaSent, photoSent, messageSent
    case savedToProfile, savedToProfileChannel, removedFromProfile, removedFromProfileChannel, linkCopied
    case archive, unarchive, saveToGalleryPremium, stealthModeActivate, stealthModeActive, noViews
    case closeFriends, contacts, selectedContacts, custom
}

enum StoryTooltipSource {
    case reaction(StoryReactionAction)
    case media([Media])
    case text
    case addedToProfile(Peer)
    case removedFromProfile(Peer)
    case linkCopied
    case notice(StoryTooltipKind, argument: String? = nil, animation: MenuAnimation? = nil)
    case tooltip(String, MenuAnimation)
}

public enum StoryViewerLoomLibrary {
    public struct Screen {
        let state: [String: Value]
        let meta: [String: Value]
        let libraries: LoomLibraries
        let media: LoomNativeControlFactory
        let layers: LoomHostedLayerFactory
        let images: LoomImageSource
        let modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController
        let onClose: () -> Void
    }

    static func make<Context: AccountContextProtocol>(context: Context, stories: StoryContentContext, initialId: StoryInitialIndex?, analyticsContext: AnalyticsContext? = nil) -> Screen {
        let session = Session(context: context, stories: stories, initialId: initialId, analyticsContext: analyticsContext)
        return session.build()
    }

    static func showStories<Context: AccountContextProtocol>(context: Context, isHidden: Bool, initialId: StoryInitialIndex?, singlePeer: Bool, analyticsContext: AnalyticsContext?, make: @escaping (Context, StoryContentContext, StoryInitialIndex?, AnalyticsContext?) -> ModalViewController?) {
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
            if let controller = make(context, storyContent, initialId, origin.restricting(peerId: slice.peer.id)) {
                showModal(with: controller, for: context.window, animationType: .animateBackground)
            }
        }
        |> ignoreValues)

        if let setProgress = initialId?.setProgress {
            setProgress(signal)
        } else {
            _ = signal.start()
        }
    }

    static func showSingleStory<Context: AccountContextProtocol>(context: Context, storyId: StoryId, initialId: StoryInitialIndex?, readGlobally: Bool, emptyCallback: (() -> Void)?, analyticsContext: AnalyticsContext?, make: @escaping (Context, StoryContentContext, StoryInitialIndex?, AnalyticsContext?) -> ModalViewController?) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: storyId.peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
        let presentation = origin.beginPresentation()
        defer { presentation.end() }

        var initialSignal: Signal<StoryId?, NoError> = context.account.postbox.transaction { transaction -> StoryId? in
            if let _ = transaction.getStory(id: storyId)?.get(Stories.StoredItem.self) {
                return storyId
            } else {
                return nil
            }
        } |> mapToSignal { id in
            if let _ = id {
                return .single(Optional(storyId))
            } else {
                return context.engine.messages.refreshStories(peerId: storyId.peerId, ids: [storyId.id])
                |> map { _ -> StoryId? in
                }
                |> then(.single(storyId))
            }
        }

        initialSignal = initialSignal |> mapToSignal { storyId in
            if let storyId = storyId {
                return context.account.postbox.transaction { transaction -> StoryId? in
                    if let _ = transaction.getStory(id: storyId)?.get(Stories.StoredItem.self) {
                        return storyId
                    } else {
                        return nil
                    }
                }
            } else {
                return .single(nil)
            }
        }

        _ = origin.preservingPresentation(showModalProgress(signal: origin.preservingPresentation(initialSignal), for: context.window)).start(next: { storyId in
            if let storyId = storyId {
                let storyContent = SingleStoryContentContextImpl(context: context, storyId: storyId, readGlobally: readGlobally)
                let _ = origin.preservingPresentation(storyContent.state
                |> filter { $0.slice != nil }
                |> take(1)
                |> deliverOnMainQueue).start(next: { state in
                    guard let slice = state.slice else { return }
                    if let controller = make(context, storyContent, initialId, origin.restricting(peerId: slice.peer.id)) {
                        showModal(with: controller, for: context.window, animationType: .animateBackground)
                    }
                })
            } else {
                emptyCallback?()
            }
        })
    }

    static func showListStory<Context: AccountContextProtocol>(context: Context, listContext: StoryListContext, peerId: PeerId, initialId: StoryInitialIndex?, analyticsContext: AnalyticsContext?, make: @escaping (Context, StoryContentContext, StoryInitialIndex?, AnalyticsContext?) -> ModalViewController?) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        let storyContent = PeerStoryListContentContextImpl(context: context, peerId: peerId, listContext: listContext, initialId: initialId?.id)
        let _ = origin.preservingPresentation(storyContent.state
        |> filter { $0.slice != nil }
        |> take(1)
        |> deliverOnMainQueue).start(next: { state in
            guard let slice = state.slice else { return }
            if let controller = make(context, storyContent, initialId, origin.restricting(peerId: slice.peer.id)) {
                showModal(with: controller, for: context.window, animationType: .animateBackground)
            }
        })
    }

    static func makeStaticImagePipeline(fallback: LoomImageSource? = nil) -> LoomImageSource {
        let pipeline = LoomImagePipeline()
        pipeline.register("storyViewer:close") { _, _, _, deliver in
            deliver(close_image, true)
            return nil
        }
        pipeline.register("storyViewer:closeHover") { _, _, _, deliver in
            deliver(close_image_hover, true)
            return nil
        }
        pipeline.register("storyViewer:prev") { _, _, _, deliver in
            deliver(prev_chevron_hover, true)
            return nil
        }
        pipeline.register("storyViewer:next") { _, _, _, deliver in
            deliver(next_chevron_hover, true)
            return nil
        }
        guard let fallback else { return pipeline }
        return StoryViewerCompositeImageSource(primary: pipeline, fallback: fallback)
    }

    private struct TooltipSpec {
        let revision: Int
        let kind: StoryTooltipKind
        let argument: String?
        let iconKey: String
        let file: TelegramMediaFile
        let colorAnimation: Bool
        let hasButton: Bool
        let entryId: PeerId
        let maxWidth: CGFloat
    }

    private struct TooltipDismissal {
        let revision: Int
        let shrinks: Bool
        let pivot: CGPoint
    }

    private struct DeleteTarget {
        let revision: Int
        let peerId: PeerId
        let storyId: Int32
    }

    private final class KeyHandlerOwner: NSObject {}

    private final class Session<Context: AccountContextProtocol> {
        let context: Context
        let stories: StoryContentContext
        var initialId: StoryInitialIndex?
        let analyticsOrigin: AnalyticsContext
        let interactions: StoryInteraction
        let chatInteraction: ChatInteraction
        let entertainment: EntertainmentViewController<Context>
        let emoji: ViewController?
        let emojiPanel = EmojiesPanel()
        let stageControl: StoryViewerStageControl
        let avatars: LoomPeerAvatars
        let thumbnails: LoomMediaImages
        let imagePipeline: LoomImageSource

        private var arguments: StoryArguments?
        private weak var hostModal: LoomModalController?
        private weak var hostScreen: LoomScreenController?
        private weak var attachedWindow: Window?
        private var windowResizeObserver: NSObjectProtocol?
        private let keyHandlerOwner = KeyHandlerOwner()
        private var spaceTimer: SwiftSignalKit.Timer?
        private var spaceIsLong = false

        private var statePublish: ((Value) -> Void)?
        private var viewportSize: NSSize
        private var currentTooltip: TooltipSpec?
        private var tooltipDismissal: TooltipDismissal?
        private var tooltipExitsAwaitingRender: Set<Int> = []
        private var tooltipRevision = 0
        private var tooltipFiles: [String: (file: TelegramMediaFile, colorAnimation: Bool)] = [:]
        private var pendingDelete: DeleteTarget?
        private var deleteRevision = 0
        private var reactionsControl: StoryViewerOverlayControl?
        private var likesControl: StoryViewerOverlayControl?
        private var previewThumbnailKeys: Set<String> = []
        private var currentAnalyticsScreen: AnalyticsScreen = .storiesViewer

        private var contextQueryState: (ChatPresentationInputQuery?, Disposable)?
        private let disposable = MetaDisposable()
        private let actionsDisposable = DisposableSet()
        private let updatesDisposable = MetaDisposable()
        private let inputSwapDisposable = MetaDisposable()
        private let slowModeDisposable = MetaDisposable()
        private let balanceDisposable = MetaDisposable()
        private let paidReplyDisposable = MetaDisposable()
        private let deleteStoryDisposable = MetaDisposable()
        private var deleteStoryOperationId: UUID?
        private var acceptsStoryDeletion = true
        private let profileStoryDisposable = MetaDisposable()
        private var profileStoryOperationId: UUID?
        private var acceptsStoryProfileChanges = true
        private let tooltipDisposable = MetaDisposable()
        private let liveCallStateDisposable = MetaDisposable()
        private var overlayTimer: SwiftSignalKit.Timer?
        private var closed = false
        private var didCleanUp = false
        private let imageCacheLease = StoryImageCacheLease()
        private var appearedOnce = false
        private var started = false

        init(context: Context, stories: StoryContentContext, initialId: StoryInitialIndex?, analyticsContext: AnalyticsContext?) {
            let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
            let presentation = origin.beginPresentation()
            defer { presentation.end() }

            self.context = context
            self.stories = stories
            self.initialId = initialId
            self.analyticsOrigin = origin
            self.interactions = StoryInteraction()
            self.chatInteraction = ChatInteraction(chatLocation: .peer(PeerId(0)), context: context)
            self.chatInteraction.inheritedAnalyticsContext = origin
            self.entertainment = EntertainmentViewController(size: NSMakeSize(350, 350), context: context, mode: .stories, presentation: darkAppearance)
            self.emoji = EmojiesController(context, panel: emojiPanel, presentation: darkAppearance, glassSurface: true)
            self.entertainment.analyticsContext = origin
            self.emoji?.analyticsContext = origin

            let bounds = context.window.contentView?.bounds ?? NSMakeRect(0, 0, 900, 700)
            self.viewportSize = bounds.size
            self.stageControl = StoryViewerStageControl(frame: bounds)
            self.thumbnails = LoomMediaImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
            self.avatars = LoomPeerAvatars(account: context.account, fallback: thumbnails) { _ in .avatar(13) }
            self.imagePipeline = StoryViewerLoomLibrary.makeStaticImagePipeline(fallback: avatars)

            self.stageControl.stageView.inputContextHelper = .init(chatInteraction: chatInteraction)
            self.stageControl.stageView.inputContextHelper.didScroll = { [weak self] in
                guard let self else { return }
                self.stageControl.stageView.updateTextInputSuggestions([], chatInteraction: self.chatInteraction, range: NSMakeRange(0, 0), animated: true)
            }
            self.stageControl.stageView.shouldPassThrough = { [weak self] point in
                self?.shouldPassStageHitThrough(at: point) ?? false
            }
            self.stageControl.stageView.onGeometryChanged = { [weak self] size in
                guard let self else { return }
                if size.width > 0, size.height > 0 {
                    self.viewportSize = size
                }
                self.publishState()
            }
            self.stageControl.stageView.onScrollClose = { [weak self] in
                self?.requestClose()
            }
            self.stageControl.stageView.onScrollCloseReactions = { [weak self] reactByFirst in
                self?.closeReactions(reactByFirst: reactByFirst)
            }
            self.stageControl.stageView.onScrollShowReactions = { [weak self] in
                self?.showReactionsIfEmpty()
            }
            self.stageControl.stageView.onScrollHasReactions = { [weak self] in
                self?.reactionsControl != nil
            }
            self.stageControl.stageView.onScrollTranslateReactions = { [weak self] delta, animated in
                guard let self, let view = self.reactionsControl?.hostedView, let current = self.stageControl.stageView.current else { return }
                let target = NSMakePoint(view.frame.minX, current.storyRect.maxY - view.frame.height + 15 + delta)
                if animated {
                    view._change(pos: target, animated: true)
                } else {
                    view.setFrameOrigin(target)
                }
            }
        }

        private let presentationDisposables = DisposableSet()

        deinit {
            cleanup()
        }

        func build() -> Screen {
            wireArgumentsAndSubscriptions()

            let libraries = LoomLibraries([LoomTelegramLibraries.storyViewer])
            libraries.implementSource("storyViewer.state") { [weak self] _, _, update in
                guard let self else { return {} }
                self.statePublish = update
                self.startIfNeeded()
                self.publishState()
                return { [weak self] in
                    self?.statePublish = nil
                }
            }
            libraries.implementAction("storyViewer.previous") { [weak self] _, _ in
                _ = self?.previous()
            }
            libraries.implementAction("storyViewer.next") { [weak self] _, _ in
                _ = self?.next()
            }
            libraries.implementAction("storyViewer.prevGroup") { [weak self] _, _ in
                self?.processGroupResult(.moveBack, animated: true)
            }
            libraries.implementAction("storyViewer.nextGroup") { [weak self] _, _ in
                self?.processGroupResult(.moveNext, animated: true)
            }
            libraries.implementAction("storyViewer.resetInput") { [weak self] _, _ in
                self?.stageControl.stageView.resetInputView()
            }
            libraries.implementAction("storyViewer.closeReactions") { [weak self] args, _ in
                let reactByFirst = args.first?.isTruthy == true
                self?.closeReactions(reactByFirst: reactByFirst)
            }
            libraries.implementAction("storyViewer.closeLikePanel") { [weak self] _, _ in
                self?.closeLikePanel()
            }
            libraries.implementAction("storyViewer.closeTooltip") { [weak self] _, _ in
                self?.closeTooltip(shrinks: false)
            }
            libraries.implementAction("storyViewer.releaseTooltip") { [weak self] args, _ in
                guard let revision = args.first?.asInt else { return }
                self?.tooltipFiles["storyViewer:tooltipIcon:\(revision)"] = nil
            }
            libraries.implementAction("storyViewer.openTooltipChat") { [weak self] args, _ in
                guard let self, let raw = args.first?.asString.flatMap(Int64.init) else { return }
                self.arguments?.openChat(PeerId(raw), nil, nil)
            }
            libraries.implementAction("storyViewer.openTooltipLink") { [weak self] args, _ in
                guard let self, args.first?.asString == "premium" else { return }
                AppActions.perform(.featureShowPremiumBoarding, self.context, (self.context.window, .storiesSaveToGallery, false, darkAppearance, nil))
            }
            libraries.implementAction("storyViewer.stopRecording") { [weak self] _, _ in
                self?.interactions.update { current in
                    var current = current
                    current.inputRecording = nil
                    return current
                }
            }
            libraries.implementAction("storyViewer.stopReadingText") { [weak self] _, _ in
                self?.interactions.update { current in
                    var current = current
                    current.readingText = false
                    return current
                }
            }
            libraries.implementAction("storyViewer.requestDelete") { [weak self] _, _ in
                _ = self?.requestDeleteCurrent()
            }
            libraries.implementAction("storyViewer.showDeleteConfirmation") { [weak self] args, call in
                guard let self, let event = args.first?.asString,
                      let revision = args.dropFirst().first?.asInt, self.pendingDelete?.revision == revision else { return }
                let data = ModalAlertData(title: appName, info: L.story.confirmDelete, ok: L.modal.delete,
                                          mode: .confirm(text: L.alert.cancel, isThird: false))
                _ = showDismissableModalAlert(for: self.context.window, data: data,
                                              layout: .init(horizontalInset: 0, usesFullHeaderInset: true), presentation: darkAppearance,
                                              completion: { _ in call.send(event, [.int(revision)]) })
            }
            libraries.implementAction("storyViewer.confirmDelete") { [weak self] args, _ in
                guard let self,
                      let rawPeer = args.first?.asString.flatMap(Int64.init),
                      let storyId = args.count > 1 ? args[1].asInt.map(Int32.init) : nil else { return }
                self.executeDelete(peerId: PeerId(rawPeer), storyId: storyId)
            }
            libraries.implementAction("storyViewer.showViewers") { [weak self] _, _ in
                guard let self, let story = self.stageControl.stageView.current?.story else { return }
                self.arguments?.showViewers(story)
            }
            libraries.implementAction("storyViewer.toggleSpacePause") { [weak self] args, _ in
                guard let self else { return }
                let isLongRelease = args.first?.isTruthy == true
                if isLongRelease {
                    if self.interactions.presentation.isSpacePaused {
                        self.interactions.update { current in
                            var current = current
                            current.isSpacePaused = false
                            return current
                        }
                    }
                } else {
                    self.interactions.update { current in
                        var current = current
                        if current.isPaused {
                            current.isSpacePaused = false
                        } else {
                            current.isSpacePaused = !current.isSpacePaused
                        }
                        return current
                    }
                }
            }
            libraries.implementAction("storyViewer.startRecordingShortcut") { [weak self] _, _ in
                self?.startRecordingShortcut()
            }
            libraries.implementAction("storyViewer.zoom") { [weak self] args, _ in
                guard let self else { return }
                if args.first?.asString == "in" {
                    self.stageControl.stageView.zoomIn()
                } else {
                    self.stageControl.stageView.zoomOut()
                }
            }
            libraries.implementAction("storyViewer.formatInput") { [weak self] args, _ in
                guard let self, let transform = args.first?.asString, let textView = self.stageControl.stageView.inputTextView else { return }
                switch transform {
                case "bold": textView.inputApplyTransform(.attribute(TextInputAttributes.bold))
                case "italic": textView.inputApplyTransform(.attribute(TextInputAttributes.italic))
                case "underline": textView.inputApplyTransform(.attribute(TextInputAttributes.underline))
                case "spoiler": textView.inputApplyTransform(.attribute(TextInputAttributes.spoiler))
                case "strikethrough": textView.inputApplyTransform(.attribute(TextInputAttributes.strikethrough))
                case "clear": textView.inputApplyTransform(.clear)
                case "url": textView.inputApplyTransform(.url)
                default: break
                }
            }
            libraries.implementAction("storyViewer.prepareClose") { [weak self] _, _ in
                self?.prepareClose()
            }

            let media: LoomNativeControlFactory = { [weak self] element, _ in
                guard let self else { return nil }
                switch element.style.image {
                case "storyViewer:stage":
                    return self.stageControl
                case "storyViewer:reactions":
                    return self.reactionsControl
                case "storyViewer:likes":
                    return self.likesControl
                default:
                    return nil
                }
            }

            let layers: LoomHostedLayerFactory = { [weak self] element in
                guard let self else { return nil }
                let key = element.style.image
                guard key.hasPrefix("storyViewer:tooltipIcon:"), let spec = self.tooltipFiles[key] else { return nil }
                let account = self.context.account
                return StoryViewerTooltipArtwork { size, view in
                    let mediaLayer = InlineStickerItemLayer(account: account, file: spec.file, size: size, playPolicy: .toEnd(from: 0), getColors: { file in
                        if file == MenuAnimation.menu_success.file {
                            return []
                        } else if spec.colorAnimation {
                            return [.init(keyPath: "", color: NSColor(0xffffff))]
                        } else {
                            return []
                        }
                    }, ignorePreview: true)
                    mediaLayer.isPlayable = true
                    mediaLayer.superview = view
                    return mediaLayer
                }
            }

            let modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController = { [weak self] screen, interactions, size in
                let controller = StoryViewerModalController(screen, modalInteractions: interactions, size: size)
                if let self {
                    screen.analyticsContext = self.analyticsOrigin
                    controller.analyticsContext = self.analyticsOrigin
                    self.hostModal = controller
                    self.hostScreen = screen
                    screen.onStateUpdate = { [weak self, weak screen] in
                        if let view = screen?.loomView {
                            self?.scheduleRenderedTooltipExits(in: view)
                        }
                    }
                    controller.scrollTarget = self.stageControl.stageView
                    controller.stageReady = self.stageControl.stageView.getReady
                    controller.replyResponder = { [weak stage = self.stageControl.stageView] in
                        stage?.inputView
                    }
                    controller.onAppear = { [weak self] modal in
                        self?.handleAppear(modal: modal)
                    }
                    controller.onWillDismiss = { [weak self] in
                        self?.prepareClose()
                    }
                    #if DEBUG
                    StoryMorphLab.closeActiveStory = { [weak self] in
                        self?.requestClose()
                    }
                    #endif
                }
                return controller
            }

            let meta: [String: Value] = [
                "width": .double(Double(viewportSize.width)),
                "height": .double(Double(viewportSize.height)),
            ]
            return Screen(
                state: ["width": .int(Int(viewportSize.width))],
                meta: meta,
                libraries: libraries,
                media: media,
                layers: layers,
                images: imagePipeline,
                modal: modal,
                onClose: cleanup
            )
        }

        private func startIfNeeded() {
            guard !started else { return }
            started = true

            let signal = stories.state |> deliverOnMainQueue
            let stealthData = context.engine.data.subscribe(
                TelegramEngine.EngineData.Item.Configuration.StoryConfigurationState()
            ) |> deliverOnMainQueue

            actionsDisposable.add(stealthData.start(next: { [weak self] data in
                self?.interactions.update { current in
                    var current = current
                    current.stealthMode = data.stealthModeState
                    return current
                }
            }))

            actionsDisposable.add(context.reactions.stateValue.start(next: { [weak self] reactions in
                self?.interactions.update { current in
                    var current = current
                    current.reactions = reactions
                    return current
                }
            }))

            actionsDisposable.add((context.starsContext.state |> deliverOnMainQueue).start(next: { [weak self] starsState in
                self?.chatInteraction.update { current in
                    return current.withUpdatedStarsState(starsState)
                }
            }))

            disposable.set(combineLatest(signal, stageControl.stageView.getReady).start(next: { [weak self] state, _ in
                guard let self else { return }
                if state.slice == nil {
                    self.initialId = nil
                    self.requestClose()
                } else {
                    self.updateAnalyticsScreen(state.slice)
                    self.updateStoryState(context: self.context, storyContext: self.stories, initial: self.initialId)
                    self.chatInteraction.update { current in
                        var current = current
                        current = current.updatedPeer { _ in
                            return state.slice?.peer._asPeer()
                        }

                        if let slice = state.slice {
                            let paidMessage = state.slice?.additionalPeerData.paidMessage
                            current = current.withUpdatedSendPaidMessageStars(paidMessage).withUpdatedAlwaysPaidMessage(FastSettings.needConfirmPaid(slice.peer.id, price: Int(paidMessage?.value ?? 0)))
                        }

                        if state.slice?.additionalPeerData.slowModeTimeout != nil, state.slice?.additionalPeerData.canAvoidRestrictions == false {
                            let slowmodeValidUntilTimeout = state.slice?.additionalPeerData.slowModeValidUntilTimestamp
                            current = current.updateSlowMode { value in
                                var value = value ?? SlowMode()
                                value = value.withUpdatedValidUntil(slowmodeValidUntilTimeout)
                                if let timeout = slowmodeValidUntilTimeout {
                                    if timeout > self.context.timestamp {
                                        value = value.withUpdatedTimeout(timeout - self.context.timestamp)
                                    } else {
                                        value = value.withUpdatedTimeout(nil)
                                    }
                                }
                                return value
                            }
                        } else {
                            current = current.updateSlowMode { _ in nil }
                        }
                        return current
                    }
                    self.entertainment.update(with: self.chatInteraction)
                }
            }))

            self.overlayTimer = SwiftSignalKit.Timer(timeout: 30 / 1000, repeat: true, completion: { [weak self] in
                DispatchQueue.main.async {
                    guard let self, !self.closed else { return }
                    self.interactions.update { current in
                        var current = current
                        let modal = self.hostModal
                        current.hasMenu = contextMenuOnScreen(filterNames: ["volume"]) || NSApp.windows.contains(where: { ($0 as? Window)?.name == "reactions" })
                        current.hasModal = FeatureNavigationHooks.shared.hasFeatureModal(.previewSender, modal)
                        || StoriesHooks.shared.findShareModal(modal) != nil
                        || self.hasLoomModalAbove
                        || FeatureNavigationHooks.shared.hasFeatureModal(.premiumBoarding, modal)
                        current.hasPopover = hasPopover(self.context.window) && !current.hasModal
                        return current
                    }
                }
            }, queue: .concurrentDefaultQueue())
            self.overlayTimer?.start()

            updatesDisposable.set(context.window.keyWindowUpdater.start(next: { [weak interactions = self.interactions] windowIsKey in
                interactions?.update { current in
                    var current = current
                    current.windowIsKey = windowIsKey
                    return current
                }
            }))

            let stars = context.starsContext.state |> deliverOnMainQueue
            balanceDisposable.set(stars.start(next: { [weak self] state in
                self?.arguments?.interaction.update { current in
                    var current = current
                    current.myStars = state?.balance
                    return current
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

        private func handleAppear(modal: LoomModalController) {
            guard !closed else { return }
            if !appearedOnce {
                appearedOnce = true
                acceptsStoryDeletion = true
                acceptsStoryProfileChanges = true
            }
            if let window = (modal.window ?? modal.modal?.window ?? context.window) as Window? {
                attachWindow(window, modal: modal)
            }
            publishState()
        }

        private func attachWindow(_ window: Window, modal: LoomModalController) {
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
                guard let self, !self.closed else { return .rejected }
                if self.isNotMainScreen {
                    return .rejected
                }
                _ = self.hostScreen?.handle("escape")
                return .invoked
            }, with: keyHandlerOwner, priority: .modal)

            window.set(handler: { [weak self] _ -> KeyHandlerResult in
                guard let self, !self.isNotMainScreen else { return .rejected }
                return self.dispatchKey("left", defaultPass: .invokeNext)
            }, with: keyHandlerOwner, for: .LeftArrow, priority: .modal)

            window.set(handler: { [weak self] _ -> KeyHandlerResult in
                guard let self, !self.isNotMainScreen else { return .rejected }
                return self.dispatchKey("right", defaultPass: .invokeNext)
            }, with: keyHandlerOwner, for: .RightArrow, priority: .modal)

            window.set(handler: { [weak self] _ -> KeyHandlerResult in
                guard let self, !self.isNotMainScreen else { return .rejected }
                return self.dispatchKey("up", defaultPass: .invokeNext)
            }, with: keyHandlerOwner, for: .UpArrow, priority: .modal)

            window.set(handler: { [weak self] _ -> KeyHandlerResult in
                guard let self, !self.isNotMainScreen else { return .rejected }
                return self.dispatchKey("down", defaultPass: .invokeNext)
            }, with: keyHandlerOwner, for: .DownArrow, priority: .modal)

            window.set(handler: { [weak self] _ -> KeyHandlerResult in
                guard let self, !self.isNotMainScreen else { return .rejected }
                return self.dispatchKey("delete")
            }, with: keyHandlerOwner, for: .Delete, priority: .modal)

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

            window.set(handler: { [weak self] _ -> KeyHandlerResult in
                guard let self, !self.isNotMainScreen else { return .rejected }
                guard self.interactions.presentation.input.inputText.isEmpty else { return .rejected }
                return self.dispatchKey("record")
            }, with: keyHandlerOwner, for: .R, priority: .modal, modifierFlags: [.command])

            window.set(handler: { [weak self] _ -> KeyHandlerResult in
                guard let self, !self.isNotMainScreen else { return .rejected }
                return self.dispatchKey("zoomIn")
            }, with: keyHandlerOwner, for: .Equal, priority: .modal, modifierFlags: [.command])

            window.set(handler: { [weak self] _ -> KeyHandlerResult in
                guard let self, !self.isNotMainScreen else { return .rejected }
                return self.dispatchKey("zoomOut")
            }, with: keyHandlerOwner, for: .Minus, priority: .modal, modifierFlags: [.command])

            window.set(handler: { [weak self] _ -> KeyHandlerResult in
                guard let self, !self.isNotMainScreen else { return .rejected }
                return self.dispatchKey("formatBold")
            }, with: keyHandlerOwner, for: .B, priority: .modal, modifierFlags: [.command])

            window.set(handler: { [weak self] _ -> KeyHandlerResult in
                guard let self, !self.isNotMainScreen else { return .rejected }
                return self.dispatchKey("formatUnderline")
            }, with: keyHandlerOwner, for: .U, priority: .modal, modifierFlags: [.shift, .command])

            window.set(handler: { [weak self] _ -> KeyHandlerResult in
                guard let self, !self.isNotMainScreen else { return .rejected }
                return self.dispatchKey("formatSpoiler")
            }, with: keyHandlerOwner, for: .P, priority: .modal, modifierFlags: [.shift, .command])

            window.set(handler: { [weak self] _ -> KeyHandlerResult in
                guard let self, !self.isNotMainScreen else { return .rejected }
                return self.dispatchKey("formatStrikethrough")
            }, with: keyHandlerOwner, for: .X, priority: .modal, modifierFlags: [.shift, .command])

            window.set(handler: { [weak self] _ -> KeyHandlerResult in
                guard let self, !self.isNotMainScreen else { return .rejected }
                return self.dispatchKey("formatClear")
            }, with: keyHandlerOwner, for: .Backslash, priority: .modal, modifierFlags: [.command])

            window.set(handler: { [weak self] _ -> KeyHandlerResult in
                guard let self, !self.isNotMainScreen else { return .rejected }
                return self.dispatchKey("formatUrl")
            }, with: keyHandlerOwner, for: .U, priority: .modal, modifierFlags: [.command])

            window.set(handler: { [weak self] _ -> KeyHandlerResult in
                guard let self, !self.isNotMainScreen else { return .rejected }
                return self.dispatchKey("formatItalic")
            }, with: keyHandlerOwner, for: .I, priority: .modal, modifierFlags: [.command])
        }

        private func dispatchKey(_ name: String, defaultPass: KeyHandlerResult = .rejected) -> KeyHandlerResult {
            guard let view = hostScreen?.loomView else { return defaultPass }
            return view.handleTaking("key", [.string(name)]) ? .invoked : defaultPass
        }

        private func resizeModal(modal: LoomModalController, window: Window) {
            guard let size = window.contentView?.frame.size, size.width > 1, size.height > 1 else { return }
            viewportSize = size
            modal.modal?.resize(with: size, animated: false)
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
            let controllers = activeModalControllers(for: window)
            guard let index = controllers.firstIndex(where: { $0 === hostModal }) else { return false }
            return controllers.dropFirst(index + 1).contains { $0 is LoomModalController }
        }

        private func shouldPassStageHitThrough(at point: NSPoint) -> Bool {
            if interactions.presentation.hasLikePanel {
                return true
            }
            let size = stageControl.stageView.frame.size
            if NSMakeRect(size.width - 50, 0, 50, 50).contains(point) {
                return true
            }
            if let revision = currentTooltip?.revision, let loomView = hostScreen?.loomView,
               let tooltip = loomView.element(id: "tooltip.\(revision)"), loomView.rect(of: tooltip).contains(point) {
                return true
            }
            guard let loomView = hostScreen?.loomView else { return false }
            return stageControl.stageView.navigationTakesHit(at: point, in: loomView)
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
            acceptsStoryDeletion = false
            deleteStoryOperationId = nil
            acceptsStoryProfileChanges = false
            profileStoryOperationId = nil
            profileStoryDisposable.set(nil)
            deleteStoryDisposable.set(nil)
            paidReplyDisposable.dispose()
            imageCacheLease.end()
            detachWindowHandlers()
            stageControl.stageView.animateDisappear(initialId)
            interactions.update { current in
                var current = current
                current.closed = true
                _ = current.mediaCall?.call?.leave(terminateIfPossible: false).start()
                current.mediaCall = nil
                return current
            }
        }

        private func cleanup() {
            guard !didCleanUp else { return }
            didCleanUp = true
            prepareClose()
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
            deleteStoryDisposable.dispose()
            profileStoryDisposable.dispose()
            tooltipDisposable.dispose()
            tooltipFiles.removeAll()
            tooltipExitsAwaitingRender.removeAll()
            liveCallStateDisposable.dispose()
            contextQueryState?.1.dispose()
            contextQueryState = nil
            chatInteraction.clean()
        }

        private func purchaseStarsForReply(amount: Int64, origin: AnalyticsContext, cancelled: @escaping () -> Void = {}, send: @escaping (AnalyticsContext) -> Void) {
            let action = chatInteraction.captureDeferredSendAction()
            let replyIsCurrent = interactions.captureReplyValidity()
            paidReplyDisposable.set(nil)
            if AppActions.perform(.featureShowStarsPurchaseForStoryReply, context, (context.window, amount, origin, { [weak self] paid in
                guard let self, !self.closed, paid, replyIsCurrent(), action.isAvailable else { cancelled(); return }
                let balance = self.context.starsContext.state |> map { $0?.balance.value } |> deliverOnMainQueue
                let ready = storyPaidReplyBalanceReady(balance, required: amount, isCurrent: { [weak self] in self?.closed == false && replyIsCurrent() && action.isAvailable })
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
            _ = (attachedWindow ?? context.window).makeFirstResponder(stageControl.stageView.inputView)
        }

        private func updateStoryState(context: any AccountContextProtocol, storyContext: StoryContentContext, initial: StoryInitialIndex?) {
            guard let state = storyContext.stateValue else { return }

            var updated = false
            interactions.update(animated: false) { current in
                var current = current
                updated = current.entryId != state.slice?.peer.id || current.storyId != state.slice?.item.storyItem.id
                current.entryId = state.slice?.peer.id
                current.storyId = state.slice?.item.storyItem.id
                current.canRecordVoice = state.slice?.additionalPeerData.areVoiceMessagesAvailable == true
                current.canViewStats = state.slice?.additionalPeerData.canViewStats == true
                current.isProfileIntended = false
                if updated {
                    current.magnified = false
                    current.readingText = false
                    current.mouseDown = false
                    current.longDown = false
                    current.isAreaActivated = false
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
                            peerId: state.slice?.peer.id,
                            isChannel: false,
                            invite: nil,
                            joinAsPeerId: nil,
                            initialInfo: nil,
                            isStream: true,
                            streamPeerId: state.slice?.peer.id,
                            keyPair: nil,
                            conferenceSourceId: nil,
                            isConference: false,
                            initialOutput: .init(isMuted: true),
                            isLiveStream: true
                        ), test: NSApp.currentEvent?.modifierFlags.contains(.command) == true)
                    }
                }
                return current
            }

            if let call = interactions.presentation.mediaCall?.call {
                liveCallStateDisposable.set(combineLatest(queue: .mainQueue(), call.members, call.state, call.messagesState).startStandalone(next: { [weak self] members, state, messages in
                    self?.interactions.update { current in
                        var current = current
                        current.mediaCall?.members = members
                        current.mediaCall?.state = state
                        current.mediaCall?.messages = messages
                        let callValue = current.mediaCall?.test == true ? 35 : state.messagesEnabled?.sendPaidMessagesStars ?? 0
                        let currentValue = current.messageStarPrice ?? 0
                        if callValue > 0 {
                            current.messageStarPrice = max(callValue, currentValue)
                        }
                        return current
                    }
                }))
            } else {
                liveCallStateDisposable.set(nil)
            }

            stageControl.stageView.update(context: context, storyContext: storyContext, initial: initial)

            if updated {
                closeTooltip()
                if let peerId = state.slice?.peer.id, let story = state.slice?.item.storyItem {
                    let accept = peerId == context.peerId || state.slice?.additionalPeerData.canViewStats == true
                    let isChannel = peerId.namespace == Namespaces.Peer.CloudChannel
                    if accept {
                        let list = context.engine.messages.storyViewList(peerId: peerId, id: story.id, views: story.views ?? .init(seenCount: 0, reactedCount: 0, forwardCount: 0, seenPeers: [], reactions: [], hasList: false), listMode: .everyone, sortMode: isChannel ? .repostsFirst : .reactionsFirst)
                        stageControl.stageView.storyViewList = list
                        list.loadMore()
                    } else {
                        stageControl.stageView.storyViewList = nil
                    }
                } else {
                    stageControl.stageView.storyViewList = nil
                }
            }

            updateAdjacentPreviews(state: state)
            publishState()
        }

        private func updateAdjacentPreviews(state: StoryContentContextState) {
            var peers: [Peer] = []
            var items: [String: LoomMediaImages.Item] = [:]
            if let prev = state.previousSlice {
                let peer = prev.peer._asPeer()
                peers.append(peer)
                let key = previewMediaKey(side: "prev", slice: prev)
                if let item = makeStoryPreviewItem(peer: peer, story: prev.item.storyItem) {
                    items[key] = item
                }
            }
            if let next = state.nextSlice {
                let peer = next.peer._asPeer()
                peers.append(peer)
                let key = previewMediaKey(side: "next", slice: next)
                if let item = makeStoryPreviewItem(peer: peer, story: next.item.storyItem) {
                    items[key] = item
                }
            }
            if !peers.isEmpty {
                avatars.update(peers)
            }
            let nextKeys = Set(items.keys)
            let stale = Array(previewThumbnailKeys.subtracting(nextKeys))
            if !stale.isEmpty {
                thumbnails.remove(stale)
            }
            if !items.isEmpty {
                thumbnails.update(items)
            }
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

        private func previous() -> KeyHandlerResult {
            if reactionsControl != nil {
                closeReactions()
                return .invoked
            }
            let p = interactions.presentation
            if p.hasPopover || p.inputInFocus {
                return .invokeNext
            }
            guard !p.inTransition, let result = stageControl.stageView.current?.previous() else {
                return .invokeNext
            }
            if result == .invoked {
                stories.navigate(navigation: .item(.previous))
            } else if result == .moveBack {
                if stories.stateValue?.previousSlice == nil {
                    stageControl.stageView.current?.restart()
                } else {
                    processGroupResult(result, animated: true)
                }
            }
            return .invoked
        }

        private func next() -> KeyHandlerResult {
            let p = interactions.presentation
            if p.hasPopover {
                return .invokeNext
            }
            if reactionsControl != nil {
                closeReactions()
                return .invoked
            }
            if p.inputInFocus {
                return .invokeNext
            }
            guard !p.inTransition, let result = stageControl.stageView.current?.next() else {
                return .invokeNext
            }
            if result == .invoked {
                stories.navigate(navigation: .item(.next))
            } else if result == .moveNext {
                if stories.stateValue?.nextSlice == nil {
                    requestClose()
                } else {
                    processGroupResult(result, animated: true)
                }
            }
            return .invoked
        }

        private func processGroupResult(_ result: StoryListView.UpdateIndexResult, animated: Bool, bySwipe: Bool = false) {
            guard !interactions.presentation.inTransition else { return }
            if reactionsControl != nil {
                closeReactions()
                return
            } else if interactions.presentation.inputInFocus {
                stageControl.stageView.resetInputView()
                return
            }
            stageControl.stageView.processGroupResult(result, animated: animated, bySwipe: bySwipe)
            publishState()
        }

        private func showReactionsIfEmpty() {
            if interactions.presentation.input.inputText.isEmpty, interactions.presentation.mediaCall == nil {
                arguments?.showReactionsPanel()
            }
        }

        private func showReactions(_ view: NSView) {
            guard stageControl.stageView.current != nil, !interactions.presentation.hasReactions, reactionsControl == nil else {
                return
            }
            reactionsControl = StoryViewerReactionsControl(view: view)
            interactions.update { current in
                var current = current
                current.hasReactions = true
                return current
            }
            publishState()
        }

        private func closeReactions(reactByFirst: Bool = false) {
            if reactByFirst {
                if let view = reactionsControl?.hostedView as? ContextAddReactionsListView {
                    stageControl.stageView.makeParabollic = false
                    view.invokeFirst()
                    return
                }
            }
            let hadReactions = reactionsControl != nil
            reactionsControl = nil
            var resetInput = false
            if interactions.presentation.input.inputText.isEmpty, hadReactions {
                if !interactions.presentation.hasPopover {
                    stageControl.stageView.resetInputView()
                    resetInput = true
                }
            }
            interactions.update { current in
                var current = current
                current.hasReactions = false
                if resetInput {
                    current.inputInFocus = false
                }
                return current
            }
            publishState()
        }

        private func showLikePanel(_ view: NSView) {
            guard stageControl.stageView.current != nil, likesControl == nil else {
                return
            }
            likesControl = StoryViewerOverlayControl(view: view)
            interactions.update { current in
                var current = current
                current.hasLikePanel = true
                return current
            }
            publishState()
        }

        private func closeLikePanel() {
            likesControl = nil
            interactions.update { current in
                var current = current
                current.hasLikePanel = false
                return current
            }
            publishState()
        }

        private func closeTooltip(shrinks: Bool = true) {
            tooltipDisposable.set(nil)
            guard let tooltip = currentTooltip else { return }
            currentTooltip = nil
            if let layer = hostScreen?.loomView?.element(id: "tooltip.\(tooltip.revision)")?.renderObject as? CALayer {
                let center = CGPoint(x: layer.bounds.width / 2, y: layer.bounds.height / 2)
                let scale = System.backingScale
                let pivot = CGPoint(x: floorToScreenPixels(scale, center.x) - center.x, y: floorToScreenPixels(scale, center.y) - center.y)
                tooltipDismissal = TooltipDismissal(revision: tooltip.revision, shrinks: shrinks, pivot: pivot)
                tooltipExitsAwaitingRender.insert(tooltip.revision)
            } else {
                tooltipDismissal = nil
                tooltipFiles[tooltip.iconKey] = nil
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
            stageControl.stageView.resetInputView()
            closeTooltip()

            guard let current = stageControl.stageView.current, let entryId = interactions.presentation.entryId else {
                return
            }

            let kind: StoryTooltipKind
            var argument: String?
            let mediaFile: TelegramMediaFile
            let hasButton: Bool
            var colorAnimation = false
            switch source {
            case let .media(medias):
                if medias.count > 1 {
                    kind = .reactionSent
                } else if let media = medias.first {
                    if let file = media as? TelegramMediaFile {
                        if file.isSticker || file.isAnimatedSticker || file.isVideoSticker {
                            kind = .stickerSent
                        } else if file.isVideo && file.isAnimated {
                            kind = .gifSent
                        } else if file.isVideo {
                            kind = .videoSent
                        } else if file.isMusic || file.isMusicFile {
                            kind = .audioSent
                        } else {
                            kind = .mediaSent
                        }
                    } else if media is TelegramMediaImage {
                        kind = .photoSent
                    } else {
                        kind = .mediaSent
                    }
                } else {
                    kind = .mediaSent
                }
                mediaFile = MenuAnimation.menu_success.file
                hasButton = true
            case let .reaction(reaction):
                kind = .reactionSent
                var file: TelegramMediaFile?
                switch reaction.item {
                case let .custom(_, f):
                    file = f
                case let .builtin(string):
                    let found = context.reactions.available?.reactions.first(where: { $0.value.string == string })
                    file = found?.selectAnimation._parse()
                case .stars:
                    break
                }
                mediaFile = file ?? MenuAnimation.menu_success.file
                hasButton = true
            case .text:
                kind = .messageSent
                mediaFile = MenuAnimation.menu_success.file
                hasButton = true
            case let .addedToProfile(peer):
                kind = peer.isChannel ? .savedToProfileChannel : .savedToProfile
                mediaFile = MenuAnimation.menu_success.file
                hasButton = false
            case let .removedFromProfile(peer):
                kind = peer.isChannel ? .removedFromProfileChannel : .removedFromProfile
                mediaFile = MenuAnimation.menu_success.file
                hasButton = false
            case .linkCopied:
                kind = .linkCopied
                mediaFile = MenuAnimation.menu_success.file
                hasButton = false
            case let .notice(notice, value, animation):
                kind = notice
                argument = value
                mediaFile = (animation ?? .menu_success).file
                hasButton = false
                colorAnimation = animation != nil
            case let .tooltip(text, animation):
                kind = .custom
                argument = text
                mediaFile = animation.file
                hasButton = false
                colorAnimation = true
            }

            tooltipRevision += 1
            let rev = tooltipRevision
            let iconKey = "storyViewer:tooltipIcon:\(rev)"
            tooltipFiles[iconKey] = (mediaFile, colorAnimation)
            currentTooltip = TooltipSpec(
                revision: rev,
                kind: kind,
                argument: argument,
                iconKey: iconKey,
                file: mediaFile,
                colorAnimation: colorAnimation,
                hasButton: hasButton,
                entryId: entryId,
                maxWidth: max(120, current.contentRect.width - 20)
            )
            publishState()

            let timer = Signal<Void, NoError>.single(Void()) |> delay(4.5, queue: .mainQueue())
            tooltipDisposable.set(timer.start(completed: { [weak self] in
                guard let self, self.currentTooltip?.revision == rev else { return }
                self.closeTooltip(shrinks: false)
            }))
        }

        private func requestDeleteCurrent() -> KeyHandlerResult {
            if let story = stageControl.stageView.current?.story, !interactions.presentation.inputInFocus {
                if interactions.presentation.entryId == context.peerId {
                    requestDelete(story: story)
                    return .invoked
                }
            }
            return .rejected
        }

        private func requestDelete(story: StoryContentItem) {
            guard !closed, acceptsStoryDeletion, deleteStoryOperationId == nil, profileStoryOperationId == nil, let peerId = story.peerId else { return }
            deleteRevision += 1
            pendingDelete = DeleteTarget(revision: deleteRevision, peerId: peerId, storyId: story.storyItem.id)
            publishState()
        }

        private func executeDelete(peerId: PeerId, storyId: Int32) {
            pendingDelete = nil
            guard !closed, acceptsStoryDeletion, deleteStoryOperationId == nil, profileStoryOperationId == nil else {
                publishState()
                return
            }
            let operationId = UUID()
            deleteStoryOperationId = operationId
            let requestDisposable = MetaDisposable()
            deleteStoryDisposable.set(requestDisposable)
            let signal = context.engine.messages.deleteStories(peerId: peerId, ids: [storyId])
            |> deliverOnMainQueue
            |> afterDisposed { [weak self] in
                if self?.deleteStoryOperationId == operationId { self?.deleteStoryOperationId = nil }
            }
            requestDisposable.set(showModalProgress(signal: signal, for: context.window).start(error: { [weak self] _ in
                guard let self, !self.closed, self.acceptsStoryDeletion, self.deleteStoryOperationId == operationId else { return }
                alert(for: self.context.window, info: L.unscoped.unknownError)
            }, completed: { [weak self] in
                guard let self, !self.closed, self.acceptsStoryDeletion, self.deleteStoryOperationId == operationId,
                      let slice = self.stories.stateValue?.slice, slice.peer.id == peerId, slice.item.storyItem.id == storyId else { return }
                if slice.nextItemId != nil {
                    self.stories.navigate(navigation: .item(.next))
                } else if slice.previousItemId != nil {
                    self.stories.navigate(navigation: .item(.previous))
                } else {
                    self.requestClose()
                }
            }))
            publishState()
        }

        private func startRecordingShortcut() {
            guard interactions.presentation.input.inputText.isEmpty else { return }
            if !interactions.presentation.canRecordVoice {
                stageControl.stageView.showVoiceError()
            } else {
                let analyticsContext = chatInteraction.peer.map { chatInteraction.captureAnalyticsContext(sourcePeerId: $0.id) } ?? Analytics.shared.unresolvedContext()
                interactions.startRecording(context: context, analyticsContext: analyticsContext, autohold: true, via: .shortcut, sendMedia: { [weak chatInteraction = self.chatInteraction] medias in
                    chatInteraction?.sendMediaObserved(medias, journey: nil, analyticsContext: analyticsContext)
                }, sendRecordingMedia: { [weak chatInteraction = self.chatInteraction] medias, request in
                    guard let chatInteraction else {
                        request?.end()
                        return
                    }
                    chatInteraction.sendRecordingMediaObserved(medias, analyticsContext: analyticsContext, request: request)
                })
            }
        }

        private func previewValue(side: String, slice: StoryContentContextState.FocusedSlice?, hasOverlay: Bool) -> Value {
            guard let slice, !hasOverlay else { return .null }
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
            let current = stageControl.stageView.current
            let contentRect = current?.contentRect ?? NSMakeRect((viewportSize.width - 360) / 2, 20, 360, viewportSize.height)
            let storyBottom = current?.storyRect.maxY ?? max(40, viewportSize.height - 90)
            let hasOverlay = p.hasModal || p.hasMenu || p.hasPopover || p.inTransition
            let hasNextGroup = contentState?.nextSlice != nil || contentState?.slice?.nextItemId != nil
            let hasPrevGroup = contentState?.previousSlice != nil || contentState?.slice?.previousItemId != nil
            let hasNextSlice = contentState?.nextSlice != nil
            let hasPrevSlice = contentState?.previousSlice != nil
            let isOwnStory = current?.story?.peerId == context.peerId
            let hasOverlayModal = hasLoomModalAbove

            let tooltipValue: Value
            if let t = currentTooltip {
                tooltipValue = .record([
                    "revision": .int(t.revision),
                    "kind": .string(t.kind.rawValue),
                    "argument": t.argument.map(Value.string) ?? .null,
                    "icon": .string(t.iconKey),
                    "hasButton": .bool(t.hasButton),
                    "entryId": .string(String(t.entryId.toInt64())),
                    "maxWidth": .double(Double(t.maxWidth)),
                ])
            } else {
                tooltipValue = .null
            }

            let tooltipDismissalValue = tooltipDismissal.map { dismissal in
                Value.record([
                    "revision": .int(dismissal.revision),
                    "shrinks": .bool(dismissal.shrinks),
                    "pivotX": .double(Double(dismissal.pivot.x)),
                    "pivotY": .double(Double(dismissal.pivot.y)),
                ])
            } ?? .null

            let pendingDeleteValue: Value
            if let d = pendingDelete {
                pendingDeleteValue = .record([
                    "revision": .int(d.revision),
                    "peerId": .string(String(d.peerId.toInt64())),
                    "storyId": .int(Int(d.storyId)),
                ])
            } else {
                pendingDeleteValue = .null
            }

            let reactionsSize = reactionsControl?.hostedView.frame.size ?? .zero
            let likesSize = likesControl?.hostedView.frame.size ?? .zero

            statePublish(.record([
                "ready": .bool(current != nil),
                "viewportWidth": .double(Double(viewportSize.width)),
                "viewportHeight": .double(Double(viewportSize.height)),
                "contentX": .double(Double(contentRect.minX)),
                "contentY": .double(Double(contentRect.minY)),
                "contentWidth": .double(Double(contentRect.width)),
                "contentHeight": .double(Double(contentRect.height)),
                "storyBottom": .double(Double(storyBottom)),
                "hasNextGroup": .bool(hasNextGroup),
                "hasPrevGroup": .bool(hasPrevGroup),
                "hasNextSlice": .bool(hasNextSlice),
                "hasPrevSlice": .bool(hasPrevSlice),
                "hasOverlay": .bool(hasOverlay),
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
                "isPaused": .bool(p.isPaused),
                "isOwnStory": .bool(isOwnStory),
                "hasInput": .bool(current?.hasInput == true),
                "isLiveStream": .bool(p.mediaCall != nil),
                "prevPreview": previewValue(side: "prev", slice: contentState?.previousSlice, hasOverlay: hasOverlay),
                "nextPreview": previewValue(side: "next", slice: contentState?.nextSlice, hasOverlay: hasOverlay),
                "tooltip": tooltipValue,
                "tooltipDismissal": tooltipDismissalValue,
                "pendingDelete": pendingDeleteValue,
            ]))
        }

        private func applyChatInput(_ value: ChatPresentationInterfaceState, previous oldValue: ChatPresentationInterfaceState, animated: Bool) {
            interactions.update { current in
                var current = current
                if let entryId = current.entryId {
                    current.inputs[entryId] = value.effectiveInput
                }
                current.emojiState = value.isEmojiSection ? .emoji : .stickers
                return current
            }
            if let current = stageControl.stageView.current {
                if value.inputQueryResult != oldValue.inputQueryResult {
                    current.inputView.updateInputContext(with: value.inputQueryResult, context: stageControl.stageView.inputContextHelper, animated: animated)
                }
            }

            if value.inputQueryResult != oldValue.inputQueryResult || value.effectiveInput != oldValue.effectiveInput || value.state != oldValue.state {
                if let (updatedContextQueryState, updatedContextQuerySignal) = contextQueryResultStateForChatInterfacePresentationState(value, context: context, currentQuery: contextQueryState?.0) {
                    contextQueryState?.1.dispose()
                    var inScope = true
                    var inScopeResult: ((ChatPresentationInputQueryResult?) -> ChatPresentationInputQueryResult?)?
                    contextQueryState = (updatedContextQueryState, (updatedContextQuerySignal |> deliverOnMainQueue).start(next: { [weak self] result in
                        if let strongSelf = self {
                            if Thread.isMainThread && inScope {
                                inScope = false
                                inScopeResult = result
                            } else {
                                strongSelf.chatInteraction.update(animated: animated) {
                                    $0.updatedInputQueryResult { previousResult in
                                        return result(previousResult)
                                    }
                                }
                            }
                        }
                    }))
                    inScope = false
                    if let inScopeResult = inScopeResult {
                        chatInteraction.update(animated: animated) {
                            $0.updatedInputQueryResult { previousResult in
                                return inScopeResult(previousResult)
                            }
                        }
                    }
                }
            }

            if let until = value.slowMode?.validUntil, until > context.timestamp {
                let signal = Signal<Void, NoError>.single(Void()) |> then(.single(Void()) |> delay(0.2, queue: .mainQueue()) |> restart)
                slowModeDisposable.set(signal.start(next: { [weak self] in
                    guard let self else { return }
                    if until < self.context.timestamp {
                        self.arguments?.interaction.update { current in
                            var current = current
                            current.slowMode = value.slowMode?.withUpdatedTimeout(nil)
                            return current
                        }
                    } else {
                        self.arguments?.interaction.update { current in
                            var current = current
                            current.slowMode = value.slowMode?.withUpdatedTimeout(until - self.context.timestamp)
                            return current
                        }
                    }
                }))
            } else {
                slowModeDisposable.set(nil)
                if let slowMode = value.slowMode, slowMode.timeout != nil {
                    DispatchQueue.main.async { [weak self] in
                        self?.arguments?.interaction.update { current in
                            var current = current
                            current.slowMode = value.slowMode?.withUpdatedTimeout(nil)
                            return current
                        }
                    }
                }
            }
            updateStage(animated: animated)
        }

        private func applyStoryState(_ value: StoryInteraction.State, previous oldValue: StoryInteraction.State, animated: Bool) {
            chatInteraction.update {
                $0.withUpdatedEffectiveInputState(value.input)
            }

            if value.input != oldValue.input || value.inputInFocus != oldValue.inputInFocus {
                if value.input.inputText.isEmpty, value.inputInFocus {
                    showReactionsIfEmpty()
                } else {
                    closeReactions()
                }
                if value.inputInFocus {
                    chatInteraction.update { $0.withoutSelectionState() }
                } else {
                    chatInteraction.update { $0.withSelectionState() }
                }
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
                let textInputContextState = textInputStateContextQueryRangeAndType(input, includeContext: false)
                var cleanup = true
                if let textInputContextState = textInputContextState {
                    if textInputContextState.1.contains(.swapEmoji), value.inputInFocus {
                        let stringRange = textInputContextState.0
                        let range = NSRange(string: input.inputText, range: stringRange)
                        if !input.isAnimatedEmoji(at: range) {
                            let query = String(input.inputText[stringRange])
                            let signal = InputSwapSuggestionsPanelItems(query, peerId: chatInteraction.peerId, context: chatInteraction.interactionContext)
                            |> deliverOnMainQueue
                            inputSwapDisposable.set(signal.start(next: { [weak self] files in
                                if let self {
                                    self.stageControl.stageView.updateTextInputSuggestions(files, chatInteraction: self.chatInteraction, range: range, animated: animated)
                                }
                            }))
                            cleanup = false
                        }
                    }
                }
                if cleanup {
                    stageControl.stageView.updateTextInputSuggestions([], chatInteraction: chatInteraction, range: NSMakeRange(0, 0), animated: animated)
                    inputSwapDisposable.set(nil)
                }
            }
            updateStage(animated: animated)
        }

        private func updateStage(animated: Bool) {
            let transition: ContainedViewLayoutTransition = animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate
            stageControl.stageView.updateLayout(size: stageControl.stageView.frame.size, transition: transition)
            publishState()
        }

        private func wireArgumentsAndSubscriptions() {
            let context = self.context
            let chatInteraction = self.chatInteraction
            let interactions = self.interactions

            let openChat: (PeerId, MessageId?, ChatInitialAction?) -> Void = { [weak self] peerId, messageId, initial in
                let open: () -> Void = { [weak self] in
                    let controller = context.bindings.rootNavigation().controller as? ChatController<Context>
                    if controller?.chatLocation.peerId != peerId {
                        context.bindings.rootNavigation().push(ChatAdditionController(context: context, chatLocation: .peer(peerId), focusTarget: .init(messageId: messageId), initialAction: initial))
                    } else {
                        if let target = ChatFocusTarget(messageId: messageId) {
                            controller?.chatInteraction.focusMessageId(nil, target, .CenterEmpty)
                        }
                    }
                    self?.requestClose()
                }

                if let messageId = messageId {
                    let _ = ((context.engine.messages.getMessagesLoadIfNecessary([messageId], strategy: .cloud(skipLocal: false))
                    |> mapToSignal { result -> Signal<Message?, GetMessagesError> in
                        if case let .result(messages) = result {
                            return .single(messages.first)
                        } else {
                            return .never()
                        }
                    })
                    |> deliverOnMainQueue).startStandalone(next: { message in
                        if message != nil {
                            open()
                        } else {
                            showModalText(for: context.window, text: L.chat.openMessageNotExist)
                        }
                    })
                } else {
                    open()
                }
            }

            let openPeerInfo: (PeerId, NSView?) -> Void = { [weak self] peerId, view in
                if peerId != context.peerId {
                    let openforce: () -> Void = {
                        AppActions.perform(.storiesPushPeerInfoIfNeeded, context, peerId)
                        self?.requestClose()
                        closeAllModals(window: context.window)
                    }

                    if let view = view, let event = Control.currentInteractionEvent {
                        let data = context.engine.data.subscribe(
                            TelegramEngine.EngineData.Item.Peer.Peer(id: peerId),
                            TelegramEngine.EngineData.Item.Peer.AboutText(id: peerId)
                        ) |> take(1) |> deliverOnMainQueue

                        _ = data.start(next: { [weak view] data in
                            guard let peer = data.0, let view = view else { return }

                            var firstBlock: [ContextMenuItem] = []
                            var secondBlock: [ContextMenuItem] = []

                            if let item = AppActions.perform(.featureMakeGroupCallAvatarMenuItem, context, peer._asPeer()) ?? nil {
                                firstBlock.append(item)
                            }

                            firstBlock.append(ContextMenuItem(peer._asPeer().displayTitle, handler: {
                                openforce()
                            }, itemImage: MenuAnimation.menu_open_profile.value))

                            if let username = peer.addressName {
                                firstBlock.append(ContextMenuItem("\(username)", handler: {
                                    openforce()
                                }, itemImage: MenuAnimation.menu_atsign.value))
                            }

                            switch data.1 {
                            case let .known(about):
                                if let about = about, !about.isEmpty {
                                    firstBlock.append(ContextMenuItem(about, handler: {
                                        openforce()
                                    }, itemImage: MenuAnimation.menu_bio.value, removeTail: false, overrideWidth: 200))
                                }
                            default:
                                break
                            }

                            let chatText = peer._asPeer().isChannel ? L.story.avatarContextOpenChannel : L.story.avatarContextSendMessage
                            secondBlock.append(ContextMenuItem(chatText, handler: {
                                openChat(peerId, nil, nil)
                            }, itemImage: MenuAnimation.menu_read.value))

                            let blocks: [[ContextMenuItem]] = [firstBlock, secondBlock].filter { !$0.isEmpty }
                            var items: [ContextMenuItem] = []
                            for (i, block) in blocks.enumerated() {
                                if i != 0 {
                                    items.append(ContextSeparatorItem())
                                }
                                items.append(contentsOf: block)
                            }

                            let menu = ContextMenu(presentation: AppMenu.Presentation(colors: darkAppearance.colors))
                            for item in items {
                                menu.addItem(item)
                            }
                            AppMenu.show(menu: menu, event: event, for: view)
                        })
                    } else {
                        openforce()
                    }
                } else {
                    StoryMediaController.push(context: context, peerId: context.peerId, listContext: PeerStoryListContext(account: context.account, peerId: context.peerId, isArchived: false, folderId: nil), standalone: true)
                    self?.requestClose()
                }
            }

            let copyLink: (StoryContentItem) -> Void = { [weak self] story in
                if let peerId = story.peerId, story.canCopyLink {
                    let signal = showModalProgress(signal: context.engine.messages.exportStoryLink(peerId: peerId, id: story.storyItem.id), for: context.window)
                    _ = signal.start(next: { link in
                        if let link = link {
                            copyToClipboard(link)
                            self?.showTooltip(.linkCopied)
                        }
                    })
                }
            }

            let repost: (StoryContentItem) -> Void = { story in
                guard story.sharable else { return }
                if let controller = StoryPrivacyModalController(context: context, presentation: darkAppearance, reason: .share(story)) {
                    showModal(with: controller, for: context.window)
                }
            }

            let share: (StoryContentItem) -> Void = { [weak self] story in
                if let peerId = story.peerId, story.sharable {
                    let media = TelegramMediaStory(storyId: .init(peerId: peerId, id: story.storyItem.id), isMention: false)
                    AppActions.perform(.storiesShowShareStory, context, (media, story.canCopyLink, .init(peerId: peerId, id: story.storyItem.id), {
                        repost(story)
                    }, darkAppearance))
                } else {
                    self?.stageControl.stageView.showShareError()
                }
            }

            let statisticsStory: (StoryContentItem) -> Void = { [weak self] story in
                if let peer = story.peer {
                    let origin = self?.chatInteraction.captureAnalyticsContext(sourcePeerId: peer.id) ?? Analytics.shared.unresolvedContext()
                    FeatureNavigationAppActions.openStoryStatsObserved(context, story.storyItem, peer, analyticsContext: origin)
                }
                self?.requestClose()
            }

            let beforeCompletion: () -> Void = { [weak interactions] in
                interactions?.update { current in
                    var current = current
                    current.lock = true
                    return current
                }
            }

            let afterCompletion: () -> Void = { [weak interactions] in
                interactions?.update { current in
                    var current = current
                    current.lock = false
                    return current
                }
            }

            let canAvoidGroupRestrictions: () -> Bool = { [weak self] in
                return self?.stageControl.stageView.storyContext?.stateValue?.slice?.additionalPeerData.canAvoidRestrictions == true
            }

            let captureStoryReplyContext: (PeerId) -> AnalyticsContext = { [weak self] peerId in
                guard let self, let peer = self.chatInteraction.peer else { return Analytics.shared.unresolvedContext() }
                return self.chatInteraction.captureAnalyticsContext(sourcePeerId: peer.id).restricting(peerId: peerId)
            }

            let sendText: (ChatTextInputState, PeerId, Int32, StoryTooltipSource, Int64?, AnalyticsContext) -> Void = { [weak self, weak interactions] input, peerId, id, source, stars, inheritedContext in
                guard let self, !self.closed, let interactions, !interactions.presentation.lock,
                      interactions.presentation.entryId == peerId, interactions.presentation.storyId == id else { return }
                let analyticsContext = chatInteraction.captureAnalyticsContext(inherited: inheritedContext).restricting(peerId: peerId)
                let presentation = analyticsContext.beginPresentation()
                defer { presentation.end() }
                if let timeout = self.arguments?.interaction.presentation.slowMode?.timeout {
                    self.showTooltip(.tooltip(slowModeTooltipText(timeout), MenuAnimation.menu_clear_history))
                    return
                }
                let slice = self.stageControl.stageView.storyContext?.stateValue?.slice
                guard slice?.peer.id == peerId else { return }
                if let restrictionText = permissionText(from: slice?.peer._asPeer(), for: .banSendText), !canAvoidGroupRestrictions() {
                    self.showTooltip(.tooltip(restrictionText, MenuAnimation.menu_clear_history))
                    return
                }
                let call = interactions.presentation.mediaCall?.call
                guard interactions.presentation.mediaCall == nil || call != nil else { return }
                let replyIsCurrent = interactions.captureReplyValidity()
                chatInteraction.invalidateDocumentPastes()
                let sendAction = chatInteraction.captureDeferredSendAction()
                let draftAction = chatInteraction.captureDeferredSendAction()
                let clearSubmittedDraft: Bool
                if case .text = source {
                    clearSubmittedDraft = !input.inputText.isEmpty && input == interactions.presentation.input
                } else {
                    clearSubmittedDraft = false
                }
                let resolveOrigin: () -> AnalyticsContext? = { [weak self] in
                    guard let self, !self.closed, replyIsCurrent(), sendAction.takeIfCurrent() else { return nil }
                    return chatInteraction.captureAnalyticsContext(inherited: analyticsContext).restricting(peerId: peerId)
                }
                let finish: (Bool) -> Void = { [weak self, weak interactions] stream in
                    guard let self, !self.closed, let interactions, replyIsCurrent() else { return }
                    afterCompletion()
                    if clearSubmittedDraft, draftAction.takeIfCurrent() {
                        interactions.updateInput(with: "", resetFocus: true)
                        if stream { self.stageControl.stageView.resetInputView() }
                    }
                    if !stream { self.showTooltip(source) }
                }
                let purchaseForLiveStream: (Int64?, AnalyticsContext) -> Void = { amount, origin in
                    let presentation = origin.beginPresentation()
                    defer { presentation.end() }
                    AppActions.perform(.featureShowStarsPurchase, context, (context.window, .stars, nil, amount, origin))
                }
                let enqueue: (AnalyticsContext) -> Void = { origin in
                    let presentation = origin.beginPresentation()
                    defer { presentation.end() }
                    if let call {
                        let myStars = interactions.presentation.myStars?.value ?? 0
                        if myStars < (stars ?? 0) {
                            purchaseForLiveStream(stars, origin)
                            return
                        }
                        beforeCompletion()
                        if input.inputText.isEmpty, let stars {
                            call.sendStars(amount: stars)
                        } else {
                            call.sendMessage(text: input.inputText, entities: input.messageTextEntities(), paidStars: stars)
                        }
                        finish(true)
                    } else {
                        beforeCompletion()
                        _ = origin.preservingPresentation(Sender.enqueue(input: input, context: context, peerId: peerId, replyId: nil, threadId: nil, replyStoryId: .init(peerId: peerId, id: id), sendAsPeerId: nil, sendPaidMessageStars: slice?.additionalPeerData.paidMessage)).start(completed: {
                            finish(false)
                        })
                    }
                }
                let purchase: (Int64?, AnalyticsContext) -> Void = { [weak self] amount, origin in
                    guard let self, let amount else { return }
                    if call != nil {
                        purchaseForLiveStream(amount, origin)
                    } else {
                        self.purchaseStarsForReply(amount: amount, origin: origin, send: enqueue)
                    }
                }
                let invoke: () -> Void = {
                    guard let origin = resolveOrigin() else { return }
                    enqueue(origin)
                }
                let state = self.chatInteraction.presentation
                if let payStars = state.sendPaidMessageStars, let peer = state.peer, let starsState = state.starsState {
                    let starsPrice = Int(payStars.value)
                    let amount = L.star.listItemCount(starsPrice)
                    let messagesCount = 1
                    if !state.alwaysPaidMessage {
                        let messageCountText = L.chat.payStarsConfirmMessages(messagesCount)
                        verifyChatSendPayment(for: chatInteraction.interactionContext.window, header: L.chat.payStarsConfirmTitle, information: L.chat.payStarsConfirmText(peer.displayTitle, amount, amount, messageCountText), ok: L.chat.payStarsConfirmPay(messagesCount), option: L.chat.payStarsConfirmCheckbox, analyticsContext: analyticsContext, successHandler: { result in
                            guard let origin = resolveOrigin() else { return }
                            let presentation = origin.beginPresentation()
                            defer { presentation.end() }
                            if (context.starsContext.currentState?.balance.value ?? starsState.balance.value) >= starsPrice {
                                chatInteraction.update { $0.withUpdatedAlwaysPaidMessage(result == .thrid) }
                                if result == .thrid { FastSettings.toggleCofirmPaid(peer.id, price: starsPrice) }
                                enqueue(origin)
                            } else {
                                purchase(Int64(starsPrice), origin)
                            }
                        })
                    } else if (context.starsContext.currentState?.balance.value ?? starsState.balance.value) >= starsPrice {
                        invoke()
                    } else if let origin = resolveOrigin() {
                        purchase(Int64(starsPrice), origin)
                    }
                } else {
                    invoke()
                }
            }

            let toggleHide: (Peer, Bool) -> Void = { [weak self] peer, value in
                context.engine.peers.updatePeerStoriesHidden(id: peer.id, isHidden: value)
                self?.showTooltip(.notice(value ? .archive : .unarchive, argument: peer.compactDisplayTitle))
            }

            let saveGalleryPremium: () -> Void = { [weak self] in
                self?.showTooltip(.notice(.saveToGalleryPremium, animation: .menu_save_as))
            }

            let enableStealth: () -> Void = { [weak self] in
                _ = context.engine.messages.enableStoryStealthMode().start()
                self?.showTooltip(.notice(.stealthModeActivate, animation: .menu_eye_slash))
            }

            let activeStealthMode: () -> Void = { [weak self] in
                if let timestamp = self?.interactions.presentation.stealthMode.activeUntilTimestamp {
                    self?.showTooltip(.notice(.stealthModeActive, argument: smartTimeleftText(Int(timestamp - context.timestamp)), animation: .menu_eye_slash))
                }
            }

            let activateMediaArea: (MediaArea) -> Void = { [weak self] area in
                self?.arguments?.interaction.activateArea()
                self?.stageControl.stageView.current?.showMediaAreaViewer(area)
            }

            let deactivateMediaArea: (MediaArea) -> Void = { [weak self] _ in
                self?.arguments?.interaction.deactivateArea()
                self?.stageControl.stageView.current?.hideMediaAreaViewer()
            }

            let like: (StoryReactionAction) -> Void = { [weak self] reaction in
                switch reaction.item {
                case .builtin:
                    self?.stageControl.stageView.like(reaction)
                case let .custom(_, file):
                    if let file = file, file.isPremiumEmoji, !context.isPremium {
                        showModalText(for: context.window, text: L.emojiPack.premiumAlert, callback: { _ in
                            AppActions.perform(.featureShowPremiumBoarding, context, (context.window, .premiumStickers, false, darkAppearance, nil))
                        })
                    } else {
                        self?.stageControl.stageView.like(reaction)
                    }
                case .stars:
                    break
                }
            }

            let react: (StoryReactionAction) -> Void = { [weak self, weak interactions] reaction in
                if let entryId = interactions?.presentation.entryId, let id = interactions?.presentation.storyId {
                    let analyticsContext = captureStoryReplyContext(entryId)
                    let presentation = analyticsContext.beginPresentation()
                    defer { presentation.end() }
                    switch reaction.item {
                    case let .builtin(value):
                        sendText(.init(inputText: value.normalizedEmoji), entryId, id, .reaction(reaction), nil, analyticsContext)
                        self?.stageControl.stageView.playReaction(reaction)
                    case let .custom(fileId, file):
                        if let file = file, let text = file.customEmojiText {
                            if file.isPremiumEmoji, !context.isPremium {
                                let premiumAction = interactions?.captureReplyAction()
                                let premiumPresentation = analyticsContext.beginPresentation()
                                showModalText(for: context.window, text: L.emojiPack.premiumAlert, callback: { _ in
                                    withExtendedLifetime(premiumPresentation) {
                                        guard premiumAction?() == true else { return }
                                        FeatureNavigationAppActions.showPremiumBoardingObserved(context, context.window, .premiumStickers, false, darkAppearance, analyticsContext: analyticsContext)
                                    }
                                })
                            } else {
                                sendText(.init(inputText: text, selectionRange: 0..<0, attributes: [.animated(0..<text.length, text, fileId, file, nil)]), entryId, id, .reaction(reaction), nil, analyticsContext)
                                self?.stageControl.stageView.playReaction(reaction)
                            }
                        }
                    case .stars:
                        break
                    }
                }
            }

            let deleteStory: (StoryContentItem) -> Void = { [weak self] story in
                self?.requestDelete(story: story)
            }

            var previousInput = chatInteraction.presentation
            let inputUpdates = chatInteraction.presentationUpdates |> distinctUntilChanged(isEqual: { lhs, rhs in
                let lhs = lhs.value
                let rhs = rhs.value
                return lhs.effectiveInput == rhs.effectiveInput && lhs.isEmojiSection == rhs.isEmojiSection
                    && lhs.inputQueryResult == rhs.inputQueryResult && lhs.state == rhs.state && lhs.slowMode == rhs.slowMode
            }) |> deliverOnMainQueue
            presentationDisposables.add(inputUpdates.start(next: { [weak self] update in
                let oldValue = previousInput
                previousInput = update.value
                guard update.value != oldValue else { return }
                self?.applyChatInput(update.value, previous: oldValue, animated: update.animated)
            }))

            var previousStory = interactions.presentation
            presentationDisposables.add((interactions.presentationUpdates |> deliverOnMainQueue).start(next: { [weak self] update in
                let oldValue = previousStory
                previousStory = update.value
                guard update.value != oldValue else { return }
                self?.applyStoryState(update.value, previous: oldValue, animated: update.animated)
            }))

            let arguments = StoryArguments(
                context: context,
                interaction: interactions,
                chatInteraction: chatInteraction,
                showEmojiPanel: { [weak self, weak interactions] control in
                    if interactions?.presentation.mediaCall != nil, let panel = self?.emoji ?? nil {
                        showPopover(for: control, with: panel, edge: .maxX, inset: NSMakePoint(80, 10), delayBeforeShown: 0)
                    } else if let panel = self?.entertainment {
                        showPopover(for: control, with: panel, edge: .maxX, inset: NSMakePoint(38, 10), delayBeforeShown: 0)
                    }
                },
                showReactionsPanel: { [weak self, weak interactions] in
                    if let entryId = interactions?.presentation.entryId {
                        _ = storyReactions(context: context, peerId: entryId, react: react, onClose: {
                            self?.closeReactions()
                        }).start(next: { view in
                            if let view = view {
                                self?.showReactions(view)
                            }
                        })
                    }
                },
                react: react,
                likeAction: like,
                attachPhotoOrVideo: { type in
                    chatInteraction.attachPhotoOrVideo(type)
                },
                attachFile: {
                    chatInteraction.attachFile(false)
                },
                nextStory: { [weak self] in
                    _ = self?.next()
                },
                prevStory: { [weak self] in
                    _ = self?.previous()
                },
                close: { [weak self] in
                    self?.requestClose()
                },
                openPeerInfo: { peerId, view in
                    openPeerInfo(peerId, view)
                },
                openChat: { peerId, messageId, initial in
                    openChat(peerId, messageId, initial)
                },
                sendMessage: { [weak self] peerId, id in
                    if let input = self?.interactions.presentation.input {
                        sendText(input, peerId, id, .text, self?.interactions.presentation.messageStarPrice, captureStoryReplyContext(peerId))
                    }
                },
                toggleRecordType: { [weak self] in
                    FastSettings.toggleRecordingState()
                    self?.interactions.update { current in
                        var current = current
                        current.recordType = FastSettings.recordingState
                        return current
                    }
                },
                deleteStory: deleteStory,
                markAsRead: { [weak self] peerId, storyId in
                    if let peer = self?.stories.stateValue?.slice?.peer, peer.id == peerId {
                        Analytics.shared.send(AnalyticsEvents.storiesView(owner: peerId == context.peerId ? .self : .other, peerType: AnalyticsValues.PeerType(peer: peer._asPeer())))
                    }
                    self?.stories.markAsSeen(id: .init(peerId: peerId, id: storyId))
                },
                showViewers: { [weak self] story in
                    if story.storyItem.views?.seenCount == 0 {
                        self?.showTooltip(.notice(.noViews, animation: .menu_clear_history))
                    } else if let peerId = story.peer?.id,
                              let list = self?.stageControl.stageView.storyViewList,
                              let controller = StoryViewersModalController(context: context, list: list, peerId: peerId, isChannel: story.peer?._asPeer().isChannel == true, story: story.storyItem, presentation: darkAppearance, callback: { peerId in
                                  openPeerInfo(peerId, nil)
                              }, analyticsContext: captureStoryReplyContext(peerId)) {
                        showModal(with: controller, for: context.window)
                    }
                },
                share: share,
                repost: repost,
                copyLink: copyLink,
                startRecording: { [weak self] autohold in
                    guard let self else { return }
                    if self.context.peerId == self.interactions.presentation.entryId {
                        return
                    }
                    if !self.interactions.presentation.canRecordVoice {
                        self.stageControl.stageView.showVoiceError()
                    } else {
                        let analyticsContext = self.chatInteraction.peer.map { self.chatInteraction.captureAnalyticsContext(sourcePeerId: $0.id) } ?? Analytics.shared.unresolvedContext()
                        self.interactions.startRecording(context: context, analyticsContext: analyticsContext, autohold: autohold, sendMedia: { [weak chatInteraction = self.chatInteraction] medias in
                            chatInteraction?.sendMediaObserved(medias, journey: nil, analyticsContext: analyticsContext)
                        }, sendRecordingMedia: { [weak chatInteraction = self.chatInteraction] medias, request in
                            guard let chatInteraction else {
                                request?.end()
                                return
                            }
                            chatInteraction.sendRecordingMediaObserved(medias, analyticsContext: analyticsContext, request: request)
                        })
                    }
                },
                togglePinned: { [weak self] story in
                    guard let self, !self.closed, self.acceptsStoryProfileChanges, self.profileStoryOperationId == nil,
                          self.deleteStoryOperationId == nil, let peerId = story.peerId, let peer = story.peer else { return }
                    let operationId = UUID()
                    self.profileStoryOperationId = operationId
                    let requestDisposable = MetaDisposable()
                    self.profileStoryDisposable.set(requestDisposable)
                    let signal = context.engine.messages.updateStoriesArePinned(peerId: peerId, ids: [story.storyItem.id: story.storyItem], isPinned: !story.storyItem.isPinned)
                    |> deliverOnMainQueue
                    |> afterDisposed { [weak self] in
                        if self?.profileStoryOperationId == operationId { self?.profileStoryOperationId = nil }
                    }
                    requestDisposable.set(showModalProgress(signal: signal, for: context.window).start(error: { [weak self] _ in
                        guard let self, !self.closed, self.acceptsStoryProfileChanges, self.profileStoryOperationId == operationId else { return }
                        alert(for: context.window, info: L.unscoped.unknownError)
                    }, completed: { [weak self] in
                        guard let self, !self.closed, self.acceptsStoryProfileChanges, self.profileStoryOperationId == operationId,
                              let slice = self.stories.stateValue?.slice, slice.peer.id == peerId, slice.item.storyItem.id == story.storyItem.id else { return }
                        self.showTooltip(story.storyItem.isPinned ? .removedFromProfile(peer._asPeer()) : .addedToProfile(peer._asPeer()))
                    }))
                },
                hashtag: { [weak self] string in
                    let origin = self?.chatInteraction.captureAnalyticsContext() ?? Analytics.shared.unresolvedContext()
                    if let controller = StoryFoundListController(context: context, source: .hashtag(nil, string), presentation: darkAppearance, analyticsContext: origin) {
                        showModal(with: controller, for: context.window)
                    }
                },
                toggleHide: toggleHide,
                showFriendsTooltip: { [weak self] _, story in
                    guard let peer = story.peer?._asPeer() else { return }
                    let kind: StoryTooltipKind
                    let icon: MenuAnimation
                    if story.storyItem.isCloseFriends {
                        kind = .closeFriends
                        icon = MenuAnimation.menu_add_to_favorites
                    } else if story.storyItem.isContacts {
                        kind = .contacts
                        icon = MenuAnimation.menu_create_group
                    } else {
                        icon = MenuAnimation.menu_create_group
                        kind = .selectedContacts
                    }
                    self?.showTooltip(.notice(kind, argument: peer.compactDisplayTitle, animation: icon))
                },
                showTooltipText: { [weak self] text, animation in
                    self?.showTooltip(.tooltip(text, animation))
                },
                storyContextMenu: { [weak self] story in
                    guard let peer = story.peer, let presentation = self?.arguments?.interaction.presentation else {
                        return nil
                    }

                    let menu = StoryViewerLoomMenus.make(presentation: .current(darkAppearance.colors))

                    if peer.id != context.peerId {
                        let stealthModeState = presentation.stealthMode

                        if story.canCopyLink {
                            menu.addItem(ContextMenuItem(L.story.controlsMenuCopyLink, handler: {
                                copyLink(story)
                            }, itemImage: MenuAnimation.menu_copy_link.value))
                        }
                        if story.sharable {
                            menu.addItem(ContextMenuItem(L.story.controlsMenuShare, handler: {
                                share(story)
                            }, itemImage: MenuAnimation.menu_share.value))
                        }

                        if presentation.canViewStats {
                            menu.addItem(ContextMenuItem(L.story.controlsMenuStatistics, handler: {
                                statisticsStory(story)
                            }, itemImage: MenuAnimation.menu_statistics.value))
                        }

                        if presentation.mediaCall == nil {
                            if context.isPremium {
                                let hq = self?.stageControl.stageView.storyContext?.stateValue?.slice?.additionalPeerData.preferHighQualityStories ?? false
                                menu.addItem(ContextMenuItem(hq ? L.story.contextLowerQuality : L.story.contextIncreaseQuality, handler: {
                                    _ = updateBaseAppSettingsInteractively(accountManager: context.sharedContext.accountManager) {
                                        $0.withUpdatedStoriesQuaility(!hq)
                                    }.startStandalone()
                                    let title = hq ? L.story.contextLowerQualityTooltipTitle : L.story.contextIncreaseQualityTooltipTitle
                                    let text = hq ? L.story.contextLowerQualityTooltipText : L.story.contextIncreaseQualityTooltipText
                                    showStoryQualityNotice(for: context.window, text: text, title: title)
                                }, itemImage: hq ? MenuAnimation.menu_sd.value : MenuAnimation.menu_hd.value))
                            } else {
                                menu.addItem(ContextMenuItem(L.story.contextIncreaseQuality, handler: {
                                    AppActions.perform(.featureShowPremiumBoarding, context, (context.window, .storiesQuality, true, darkAppearance, nil))
                                }, itemImage: MenuAnimation.menu_hd_lock.value))
                            }
                        }

                        if !story.storyItem.isForwardingDisabled, presentation.mediaCall == nil {
                            let resource: TelegramMediaFile?
                            if let media = story.storyItem.media._asMedia() as? TelegramMediaImage {
                                if let res = media.representations.last?.resource {
                                    resource = .init(fileId: .init(namespace: 0, id: 0), partialReference: nil, resource: res, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/jpeg", size: nil, attributes: [.FileName(fileName: "Story \(stringForFullDate(timestamp: story.storyItem.timestamp)).jpeg")], alternativeRepresentations: [])
                                } else {
                                    resource = nil
                                }
                            } else if let media = story.storyItem.media._asMedia() as? TelegramMediaFile {
                                resource = media
                            } else {
                                resource = nil
                            }

                            if let resource = resource {
                                menu.addItem(ContextMenuItem(L.story.myInputSaveMedia, handler: {
                                    if context.isPremium {
                                        saveAs(resource, account: context.account)
                                    } else {
                                        saveGalleryPremium()
                                    }
                                }, itemImage: MenuAnimation.menu_save_as.value))
                            }
                        }

                        if !peer.isService {
                            if let channel = peer._asPeer() as? TelegramChannel, channel.hasPermission(.postStories) {
                                if !story.storyItem.isPinned {
                                    menu.addItem(ContextMenuItem(L.story.channelInputSaveToProfile, handler: {
                                        self?.arguments?.togglePinned(story)
                                    }, itemImage: MenuAnimation.menu_save_to_profile.value))
                                } else {
                                    menu.addItem(ContextMenuItem(L.story.channelInputRemoveFromProfile, handler: {
                                        self?.arguments?.togglePinned(story)
                                    }, itemImage: MenuAnimation.menu_clear_history.value))
                                }
                            }
                            if presentation.mediaCall == nil {
                                menu.addItem(ContextMenuItem(L.story.controlsMenuStealtMode, handler: {
                                    if stealthModeState.activeUntilTimestamp != nil {
                                        activeStealthMode()
                                    } else if let environment = InputDataUIHooks.shared.loomEnvironment(darkAppearance),
                                              let controller = LoomScreens.controller(
                                                  "stories.stealthmode",
                                                  environment: environment,
                                                  account: context,
                                                  onResult: { result in
                                                      if result == .bool(true) { enableStealth() }
                                                  }
                                              ) as? ModalViewController {
                                        showModal(with: controller, for: context.window)
                                    }
                                }, itemImage: MenuAnimation.menu_eye_slash.value))

                                if peer._asPeer().storyArchived {
                                    menu.addItem(ContextMenuItem(L.story.controlsMenuUnarchive, handler: {
                                        toggleHide(peer._asPeer(), false)
                                    }, itemImage: MenuAnimation.menu_unarchive.value))
                                } else {
                                    menu.addItem(ContextMenuItem(L.story.controlsMenuArchive, handler: {
                                        toggleHide(peer._asPeer(), true)
                                    }, itemImage: MenuAnimation.menu_archive.value))
                                }
                            }

                            if let channel = peer._asPeer() as? TelegramChannel, channel.hasPermission(.deleteStories) || story.storyItem.isMy {
                                menu.addItem(ContextSeparatorItem())
                                menu.addItem(ContextMenuItem(L.message.contextDelete, handler: {
                                    deleteStory(story)
                                }, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value))
                            } else {
                                let reportItem = ContextMenuItem(L.story.controlsMenuReport, handler: {
                                    AppActions.perform(.featureReportContent, context, (.stories(peer.id, [story.storyItem.id]), L.report.complicatedStoryTitle))
                                }, itemImage: MenuAnimation.menu_report.value)
                                menu.addItem(reportItem)
                            }
                        }
                    } else {
                        if !story.storyItem.isPinned {
                            menu.addItem(ContextMenuItem(L.story.myInputSaveToProfile, handler: {
                                self?.arguments?.togglePinned(story)
                            }, itemImage: MenuAnimation.menu_save_to_profile.value))
                        } else {
                            menu.addItem(ContextMenuItem(L.story.myInputRemoveFromProfile, handler: {
                                self?.arguments?.togglePinned(story)
                            }, itemImage: MenuAnimation.menu_clear_history.value))
                        }
                        let resource: TelegramMediaFile?
                        if let media = story.storyItem.media._asMedia() as? TelegramMediaImage {
                            if let res = media.representations.last?.resource {
                                resource = .init(fileId: .init(namespace: 0, id: 0), partialReference: nil, resource: res, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/jpeg", size: nil, attributes: [.FileName(fileName: "My Story \(stringForFullDate(timestamp: story.storyItem.timestamp)).jpeg")], alternativeRepresentations: [])
                            } else {
                                resource = nil
                            }
                        } else if let media = story.storyItem.media._asMedia() as? TelegramMediaFile {
                            resource = media
                        } else {
                            resource = nil
                        }

                        if let resource = resource {
                            menu.addItem(ContextMenuItem(L.story.myInputSaveMedia, handler: {
                                saveAs(resource, account: context.account)
                            }, itemImage: MenuAnimation.menu_save_as.value))
                        }

                        if story.sharable {
                            menu.addItem(ContextMenuItem(L.story.myInputShare, handler: {
                                self?.arguments?.share(story)
                            }, itemImage: MenuAnimation.menu_share.value))
                        }
                        if story.canCopyLink {
                            menu.addItem(ContextMenuItem(L.story.myInputCopyLink, handler: {
                                self?.arguments?.copyLink(story)
                            }, itemImage: MenuAnimation.menu_copy_link.value))
                        }
                    }

                    return menu
                },
                activateMediaArea: activateMediaArea,
                deactivateMediaArea: deactivateMediaArea,
                invokeMediaArea: { [weak self] area in
                    switch area {
                    case .venue:
                        let origin = self?.chatInteraction.captureAnalyticsContext() ?? Analytics.shared.unresolvedContext()
                        if let controller = StoryFoundListController(context: context, source: .mediaArea(area), presentation: darkAppearance, analyticsContext: origin) {
                            showModal(with: controller, for: context.window)
                        }
                    case let .channelMessage(_, messageId):
                        openChat(messageId.peerId, messageId, nil)
                        if messageId.namespace == Namespaces.Message.Cloud {
                            context.engine.feed.reportEvent(peerId: messageId.peerId, messageId: messageId.id, action: .openPost, surface: .story)
                        }
                    case let .link(_, url):
                        if let link = AppActions.perform(.storiesMakeInAppLink, context, (url.nsstring, { peerId, toChat, messageId, initialAction in
                            if toChat {
                                openChat(peerId, messageId, initialAction)
                            } else {
                                openPeerInfo(peerId, nil)
                            }
                        })) {
                            let previous = context.bindings.rootNavigation().controller
                            StoriesHooks.shared.executeInAppLink(link, { [weak self, weak previous] _ in
                                let current = context.bindings.rootNavigation().controller
                                if current != previous {
                                    self?.requestClose()
                                }
                            })
                        }
                    default:
                        break
                    }
                },
                like: { [weak self] current, state in
                    guard let peerId = state.entryId, let story = state.storyId,
                          let slice = self?.stageControl.stageView.storyContext?.stateValue?.slice,
                          slice.peer.id == peerId, slice.item.storyItem.id == story else {
                        return
                    }
                    if current != nil {
                        Analytics.shared.send(AnalyticsEvents.storiesReact())
                    }
                    _ = context.engine.messages.setStoryReaction(peerId: peerId, id: story, reaction: current, previousReaction: slice.item.storyItem.myReaction).start()
                },
                showLikePanel: { [weak self, weak interactions] _, story in
                    if let entryId = interactions?.presentation.entryId {
                        var selectedItems: [EmojiesSectionRowItem.SelectedItem] = []
                        if let reaction = story.storyItem.myReaction {
                            switch reaction {
                            case let .builtin(emoji):
                                selectedItems.append(.init(source: .builtin(emoji), type: .transparent))
                            case let .custom(fileId):
                                selectedItems.append(.init(source: .custom(fileId), type: .transparent))
                            case .stars:
                                break
                            }
                        }
                        _ = storyReactions(context: context, peerId: entryId, react: like, onClose: {
                            self?.closeLikePanel()
                        }, selectedItems: selectedItems).start(next: { view in
                            if let view = view {
                                self?.showLikePanel(view)
                            }
                        })
                    }
                },
                setupPrivacy: { story in
                    if let controller = StoryPrivacyModalController(context: context, presentation: darkAppearance, reason: .settings(story)) {
                        showModal(with: controller, for: context.window)
                    }
                },
                loadForward: { [weak self] storyId in
                    guard let state = self?.stageControl.stageView.storyContext?.stateValue else {
                        return Promise(nil)
                    }
                    return state.slice?.forwardInfoStories[storyId] ?? .init(nil)
                },
                openStory: { [weak self] storyId in
                    let origin = self?.chatInteraction.captureAnalyticsContext(sourcePeerId: storyId.peerId) ?? Analytics.shared.unresolvedContext()
                    StoryModalController.ShowSingleStory(context: context, storyId: storyId, initialId: nil, analyticsContext: origin)
                },
                setMessagePrice: { [weak self] in
                    let story = self?.stageControl.stageView.storyContext?.stateValue?.slice?.item
                    let value = self?.arguments?.interaction.presentation.messageStarPrice
                    let minValue = self?.arguments?.interaction.presentation.mediaCall?.sendPaidMessagesStars
                    let text = self?.arguments?.interaction.presentation.input.inputText ?? ""
                    let entities = self?.arguments?.interaction.presentation.input.messageTextEntities() ?? []
                    if let story {
                        if let modal = StoryStreamStarMessageController(context: context, story: story, currentValue: value, minValue: minValue, text: text, entities: entities, presentation: darkAppearance, callback: { value in
                            self?.arguments?.interaction.update { current in
                                var current = current
                                current.messageStarPrice = value
                                return current
                            }
                        }) {
                            showModal(with: modal, for: context.window)
                        }
                    }
                },
                resetMessagePrice: { [weak self] in
                    self?.arguments?.interaction.update { current in
                        var current = current
                        current.messageStarPrice = current.mediaCall?.sendPaidMessagesStars
                        return current
                    }
                },
                reactStars: { [weak self, weak interactions] fast in
                    guard let window = self?.attachedWindow ?? self?.context.window else { return }
                    let peer = self?.stageControl.stageView.storyContext?.stateValue?.slice?.peer
                    let id = interactions?.presentation.storyId
                    if let peer, let id {
                        let analyticsContext = captureStoryReplyContext(peer.id)
                        let presentation = analyticsContext.beginPresentation()
                        defer { presentation.end() }
                        if fast {
                            sendText(.init(inputText: ""), peer.id, id, .text, 1, analyticsContext)
                        } else {
                            let topPeers = interactions?.presentation.mediaCall?.messages?.topStars
                            let action = interactions?.captureReplyAction()
                            if let controller = Star_ReactionsController(context: context, source: .liveStream(peer, (topPeers ?? []), callback: .init(value: { count, _, _ in
                                guard action?() == true else { return }
                                sendText(.init(inputText: ""), peer.id, id, .text, Int64(count), analyticsContext)
                            })), presentation: darkAppearance) {
                                controller.analyticsContext = analyticsContext
                                showModal(with: controller, for: window)
                            }
                        }
                    }
                },
                toggleMessages: { [weak interactions] lastMessageId in
                    interactions?.update { current in
                        var current = current
                        if current.lastHideMessageId != nil {
                            current.lastHideMessageId = nil
                        } else {
                            current.lastHideMessageId = lastMessageId
                        }
                        return current
                    }
                },
                reportMessage: { _ in },
                deleteMessage: { [weak interactions] message, selfMessage in
                    guard let authorId = message.author?.id else { return }
                    if !selfMessage {
                        let options: [ModalOptionSet] = [
                            ModalOptionSet(title: L.supergroup.deleteRestrictionBanUser, selected: false, editable: true),
                            ModalOptionSet(title: L.supergroup.deleteRestrictionReportSpam, selected: false, editable: true),
                            ModalOptionSet(title: L.supergroup.deleteRestrictionDeleteAllMessages, selected: false, editable: true)
                        ]
                        showModal(with: ModalOptionSetController(
                            context: context,
                            options: options,
                            actionText: (L.story.liveStreamProceed, darkAppearance.colors.accent),
                            header: L.story.liveStreamAdditionalActions,
                            title: L.story.liveStreamDeleteMessage,
                            result: { result in
                                let reportSpam = result[1] == .selected
                                let deleteAll = result[2] == .selected
                                interactions?.presentation.mediaCall?.call?.deleteMessage(id: message.id, authorId: authorId, reportSpam: reportSpam, deleteAll: deleteAll)
                            },
                            presentation: darkAppearance
                        ), for: context.window)
                    } else {
                        interactions?.presentation.mediaCall?.call?.deleteMessage(id: message.id, authorId: authorId, reportSpam: false, deleteAll: false)
                    }
                }
            )

            self.arguments = arguments
            stageControl.stageView.setArguments(arguments)

            entertainment.update(with: chatInteraction)
            emojiPanel.update(with: entertainment.interactions, chatInteraction: chatInteraction)

            chatInteraction.toggleSendAs = { [weak interactions] peerId in
                interactions?.presentation.mediaCall?.call?.setDefaultSendAs(peerId)
            }

            let sendStoryFile: (TelegramMediaFile, AnalyticsContext?, AnalyticsStickerSendRequest?) -> Void = { [weak self] file, inheritedContext, stickerRequest in
                guard let self, !self.closed,
                      let peerId = self.interactions.presentation.entryId,
                      let id = self.interactions.presentation.storyId else {
                    stickerRequest?.end()
                    return
                }
                let analyticsContext: AnalyticsContext
                if let peer = chatInteraction.peer {
                    analyticsContext = chatInteraction.captureAnalyticsContext(inherited: inheritedContext ?? Analytics.shared.unresolvedContext()).restricting(peerId: peer.id).restricting(peerId: peerId)
                } else {
                    analyticsContext = Analytics.shared.unresolvedContext()
                }
                stickerRequest?.restrict(to: analyticsContext)
                let presentation = analyticsContext.beginPresentation()
                defer { presentation.end() }
                if let timeout = self.arguments?.interaction.presentation.slowMode?.timeout {
                    stickerRequest?.fail(.slowMode)
                    self.showTooltip(.tooltip(slowModeTooltipText(timeout), MenuAnimation.menu_clear_history))
                    return
                }
                let slice = self.stageControl.stageView.storyContext?.stateValue?.slice
                guard slice?.peer.id == peerId else {
                    stickerRequest?.end()
                    return
                }
                if let restrictionText = permissionText(from: slice?.peer._asPeer(), for: .banSendFiles), !canAvoidGroupRestrictions() {
                    stickerRequest?.fail(.chatPermission)
                    self.showTooltip(.tooltip(restrictionText, MenuAnimation.menu_clear_history))
                    return
                }
                let replyAction = self.interactions.captureReplyAction()
                let composerAction = chatInteraction.captureDeferredSendAction()
                let resolveOrigin: () -> AnalyticsContext? = { [weak self] in
                    guard let self, !self.closed, replyAction(), composerAction.takeIfCurrent() else {
                        stickerRequest?.end()
                        return nil
                    }
                    let origin = chatInteraction.captureAnalyticsContext(inherited: analyticsContext).restricting(peerId: peerId)
                    stickerRequest?.restrict(to: origin)
                    return origin
                }
                let enqueue: (AnalyticsContext) -> Void = { [weak self] origin in
                    let presentation = origin.beginPresentation()
                    defer { presentation.end() }
                    beforeCompletion()
                    let submission = stickerRequest?.commit(scheduled: false, silent: false)
                    _ = origin.preservingPresentation(Sender.enqueue(media: file, context: context, peerId: peerId, replyId: nil, threadId: nil, replyStoryId: .init(peerId: peerId, id: id), sendPaidMessageStars: slice?.additionalPeerData.paidMessage, observedResult: { expectedCount, ids in
                        submission?.complete {
                            guard expectedCount == 1, ids.count == 1 else { return nil }
                            return ids[0] != nil ? .accepted : .terminalFailure(.enqueueRejected)
                        }
                    })).start(completed: {
                        submission?.end()
                        afterCompletion()
                        self?.showTooltip(.media([file]))
                    })
                }
                let invoke: () -> Void = {
                    guard let origin = resolveOrigin() else { return }
                    enqueue(origin)
                }
                var awaitingTopUp = false
                let purchase: (Int, AnalyticsContext) -> Void = { [weak self] price, origin in
                    guard let self else { stickerRequest?.end(); return }
                    awaitingTopUp = true
                    self.purchaseStarsForReply(amount: Int64(price), origin: origin, cancelled: { stickerRequest?.end() }, send: enqueue)
                }
                let state = self.chatInteraction.presentation
                if let payStars = state.sendPaidMessageStars, let peer = state.peer, let starsState = state.starsState {
                    let starsPrice = Int(payStars.value)
                    let amount = L.star.listItemCount(starsPrice)
                    let messagesCount = 1
                    if !state.alwaysPaidMessage {
                        let messageCountText = L.chat.payStarsConfirmMessages(messagesCount)
                        stickerRequest?.step(.openConfirmation)
                        verifyChatSendPayment(for: chatInteraction.interactionContext.window, header: L.chat.payStarsConfirmTitle, information: L.chat.payStarsConfirmText(peer.displayTitle, amount, amount, messageCountText), ok: L.chat.payStarsConfirmPay(messagesCount), option: L.chat.payStarsConfirmCheckbox, analyticsContext: analyticsContext, successHandler: { result in
                            guard let origin = resolveOrigin() else { return }
                            let presentation = origin.beginPresentation()
                            defer { presentation.end() }
                            if (context.starsContext.currentState?.balance.value ?? starsState.balance.value) >= starsPrice {
                                chatInteraction.update { $0.withUpdatedAlwaysPaidMessage(result == .thrid) }
                                if result == .thrid { FastSettings.toggleCofirmPaid(peer.id, price: starsPrice) }
                                enqueue(origin)
                            } else {
                                purchase(starsPrice, origin)
                            }
                        }, cancelHandler: {
                            guard let origin = resolveOrigin() else { return }
                            let presentation = origin.beginPresentation()
                            defer { presentation.end() }
                            stickerRequest?.step(.cancelConfirmation)
                            stickerRequest?.cancel()
                        }, dismissed: {
                            if !awaitingTopUp { stickerRequest?.end() }
                        })
                    } else if (context.starsContext.currentState?.balance.value ?? starsState.balance.value) >= starsPrice {
                        invoke()
                    } else if let origin = resolveOrigin() {
                        purchase(starsPrice, origin)
                    }
                } else {
                    invoke()
                }
            }

            chatInteraction.sendAppFile = { file, _, _, _, _, _, _ in
                sendStoryFile(file, nil, nil)
            }
            chatInteraction.sendCreatedStickerWithAnalytics = { file, analyticsContext, request in
                sendStoryFile(file, analyticsContext, request)
            }
            chatInteraction.sendAppFileWithContext = { file, _, _, _, _, _, _, analyticsContext in
                sendStoryFile(file, analyticsContext, nil)
            }
            chatInteraction.sendPlainText = { [weak self] text in
                _ = self?.interactions.appendText(.initialize(string: text))
                self?.applyFirstResponder()
            }
            chatInteraction.appendAttributedText = { [weak self] attr in
                guard let self, let arguments = self.arguments else { return }
                let window = self.attachedWindow ?? self.context.window
                let maxEmoji = arguments.interaction.presentation.max_emoji
                let newEmojis = attr.string.emojis.count
                let currentEmojis = arguments.interaction.presentation.input.inputText.emojis.count
                if newEmojis + currentEmojis > maxEmoji {
                    showModalText(for: window, text: L.story.inputEmojiLimitReached)
                } else {
                    _ = self.interactions.appendText(attr)
                }
                self.applyFirstResponder()
            }

            chatInteraction.presentPreviewSender = { [weak chatInteraction] urls, asMedia, attributedString, analyticsContext in
                chatInteraction?.showPreviewSender(urls, asMedia, attributedString, analyticsContext: analyticsContext, journey: nil)
            }
            chatInteraction.presentPreviewSenderWithJourney = { [weak self] urls, asMedia, attributedString, inheritedContext, journey in
                guard let self, !self.closed, let peerId = self.interactions.presentation.entryId, self.interactions.presentation.storyId != nil else {
                    journey?.discard()
                    return
                }
                let replyIsCurrent = self.interactions.captureReplyValidity()
                let analyticsContext = self.chatInteraction.captureAnalyticsContext(inherited: inheritedContext).restricting(peerId: peerId)
                journey?.restrict(to: analyticsContext)
                let presentation = analyticsContext.beginPresentation()
                defer { presentation.end() }

                if self.interactions.presentation.mediaCall != nil {
                    journey?.discard()
                    return
                }

                var updated: [URL] = []
                for url in urls {
                    if url.path.contains("/T/TemporaryItems/") {
                        let newUrl = URL(fileURLWithPath: NSTemporaryDirectory() + url.path.nsstring.lastPathComponent)
                        try? FileManager.default.moveItem(at: url, to: newUrl)
                        if FileManager.default.fileExists(atPath: newUrl.path) {
                            updated.append(newUrl)
                        }
                    } else if FileManager.default.fileExists(atPath: url.path) {
                        updated.append(url)
                    }
                }
                if !updated.isEmpty {
                    if updated.count < urls.count { journey?.blocked(.missingFiles) }
                    journey?.selected(count: updated.count, mode: asMedia ? .media : .file)
                    if let controller = FeatureNavigationHooks.shared.makePreviewSenderWithContext(updated, chatInteraction, asMedia, attributedString, darkAppearance, analyticsContext) {
                        guard ChatUIHooks.shared.bindPreviewSendValidation(controller, { [weak self] in
                            guard let self, !self.closed else { return false }
                            return replyIsCurrent()
                        }) else {
                            journey?.discard()
                            return
                        }
                        if let journey { ChatUIHooks.shared.attachPreviewJourney(controller, journey) }
                        showModal(with: controller, for: context.window)
                    } else {
                        journey?.discard()
                    }
                } else {
                    journey?.fail(urls.isEmpty ? .emptySelection : .missingFiles)
                }
            }

            chatInteraction.sendMessageWithAnalytics = { _, _, _, submission, part in
                submission?.skip(part: part)
            }
            chatInteraction.sendMedias = { [weak chatInteraction] medias, caption, isCollage, additionText, silent, atDate, isSpoiler, messageEffect, leadingText in
                chatInteraction?.sendMediasObserved(medias, caption, isCollage, additionText, silent, atDate, isSpoiler, messageEffect, leadingText, submission: nil, part: 0)
            }
            chatInteraction.sendMediasWithAnalytics = { [weak self] medias, caption, isCollage, additionText, silent, atDate, isSpoiler, messageEffect, leadingText, submission, part, spoilerIndices in
                guard let self, !self.closed,
                      let peerId = self.interactions.presentation.entryId,
                      let id = self.interactions.presentation.storyId else {
                    submission?.discard()
                    return
                }
                let analyticsContext = self.chatInteraction.captureAnalyticsContext(inherited: submission?.context ?? Analytics.shared.unresolvedContext()).restricting(peerId: peerId)
                submission?.restrict(to: analyticsContext)
                let presentation = analyticsContext.beginPresentation()
                defer { presentation.end() }
                guard !medias.isEmpty else {
                    submission?.discard()
                    return
                }
                if let timeout = self.arguments?.interaction.presentation.slowMode?.timeout {
                    submission?.discard()
                    self.showTooltip(.tooltip(slowModeTooltipText(timeout), MenuAnimation.menu_clear_history))
                    return
                }
                let slice = self.stageControl.stageView.storyContext?.stateValue?.slice
                let restrictionText = permissionText(from: slice?.peer._asPeer(), for: .banSendMedia)
                if let restrictionText, !canAvoidGroupRestrictions() {
                    submission?.discard()
                    self.showTooltip(.tooltip(restrictionText, MenuAnimation.menu_clear_history))
                    return
                }
                guard slice?.peer.id == peerId else {
                    submission?.discard()
                    return
                }
                beforeCompletion()
                let resultGroup = submission?.group(part: part, count: 1)
                _ = analyticsContext.preservingPresentation(Sender.enqueue(media: medias, caption: caption, context: context, peerId: peerId, replyId: nil, threadId: nil, replyStoryId: .init(peerId: peerId, id: id), isCollage: isCollage, additionText: additionText, silent: silent, atDate: atDate?.date, isSpoiler: isSpoiler, messageEffect: messageEffect, leadingText: leadingText, sendPaidMessageStars: slice?.additionalPeerData.paidMessage, spoilerIndices: spoilerIndices, observedResult: { expectedCount, ids in
                    resultGroup?.complete(index: 0, buildResult: {
                        guard expectedCount > 0, ids.count == expectedCount else { return nil }
                        let acceptedCount = ids.compactMap { $0 }.count
                        if acceptedCount == expectedCount { return .accepted }
                        return acceptedCount == 0 ? .rejected : .partiallyAccepted
                    })
                })).start(completed: { [weak self] in
                    resultGroup?.end()
                    afterCompletion()
                    self?.showTooltip(.media(medias))
                })
            }

            chatInteraction.sendMedia = { [weak chatInteraction] container in
                chatInteraction?.sendMediaObserved(container, journey: nil)
            }
            let sendStoryMedia: ([MediaSenderContainer], AnalyticsMediaJourney?, AnalyticsContext?, AnalyticsRecordingRequest?) -> Void = { [weak self] container, journey, inheritedContext, recordingRequest in
                journey?.discard()
                let analyticsContext: AnalyticsContext
                if let peer = chatInteraction.peer, let peerId = interactions.presentation.entryId {
                    analyticsContext = chatInteraction.captureAnalyticsContext(inherited: inheritedContext ?? Analytics.shared.unresolvedContext()).restricting(peerId: peer.id).restricting(peerId: peerId)
                } else {
                    analyticsContext = Analytics.shared.unresolvedContext()
                }
                recordingRequest?.restrict(to: analyticsContext)
                let sendPresentation = analyticsContext.beginPresentation()
                defer { sendPresentation.end() }
                guard !container.isEmpty else {
                    recordingRequest?.fail(.preparation)
                    return
                }
                if let timeout = self?.arguments?.interaction.presentation.slowMode?.timeout {
                    recordingRequest?.fail(.slowMode)
                    self?.showTooltip(.tooltip(slowModeTooltipText(timeout), MenuAnimation.menu_clear_history))
                    return
                }
                let slice = self?.stageControl.stageView.storyContext?.stateValue?.slice
                let restrictionText = permissionText(from: slice?.peer._asPeer(), for: .banSendMedia)
                if let restrictionText, !canAvoidGroupRestrictions() {
                    recordingRequest?.fail(.chatPermission)
                    self?.showTooltip(.tooltip(restrictionText, MenuAnimation.menu_clear_history))
                    return
                }
                guard let self, !self.closed,
                      let peerId = interactions.presentation.entryId,
                      let id = interactions.presentation.storyId,
                      slice?.peer.id == peerId else {
                    recordingRequest?.end()
                    return
                }
                let replyAction = interactions.captureReplyAction()
                let deferredAction = chatInteraction.captureDeferredSendAction()
                let resolveSendContext: () -> AnalyticsContext? = { [weak self] in
                    guard let self, !self.closed, replyAction(), deferredAction.takeIfCurrent() else {
                        recordingRequest?.end()
                        return nil
                    }
                    let origin = chatInteraction.captureAnalyticsContext(inherited: analyticsContext).restricting(peerId: peerId)
                    recordingRequest?.restrict(to: origin)
                    return origin
                }
                let enqueue: (AnalyticsContext) -> Void = { [weak self] sendContext in
                    let presentation = sendContext.beginPresentation()
                    defer { presentation.end() }
                    beforeCompletion()
                    let send = sendContext.preservingPresentation(Sender.enqueue(media: container, context: context, peerId: peerId, replyId: nil, threadId: nil, replyStoryId: .init(peerId: peerId, id: id), sendPaidMessageStars: slice?.additionalPeerData.paidMessage))
                    let recordingSubmission = recordingRequest?.commit(scheduled: false)
                    _ = send.start(next: { ids in
                        recordingSubmission?.complete {
                            guard container.count == 1, ids.count == 1 else { return nil }
                            return ids[0] != nil
                        }
                    }, completed: {
                        recordingSubmission?.end()
                        afterCompletion()
                        self?.showTooltip(.media([]))
                    })
                }
                let invoke: () -> Void = {
                    guard let origin = resolveSendContext() else { return }
                    enqueue(origin)
                }
                var awaitingTopUp = false
                let purchase: (Int, AnalyticsContext) -> Void = { [weak self] price, origin in
                    guard let self else { recordingRequest?.end(); return }
                    awaitingTopUp = true
                    self.purchaseStarsForReply(amount: Int64(price), origin: origin, cancelled: { recordingRequest?.end() }, send: enqueue)
                }
                let presentation = self.chatInteraction.presentation
                if let payStars = presentation.sendPaidMessageStars, let peer = presentation.peer, let starsState = presentation.starsState {
                    let starsPrice = Int(payStars.value)
                    let amount = L.star.listItemCount(starsPrice)
                    let messagesCount = 1
                    if !presentation.alwaysPaidMessage {
                        let messageCountText = L.chat.payStarsConfirmMessages(messagesCount)
                        recordingRequest?.step(.openConfirmation)
                        verifyChatSendPayment(for: chatInteraction.interactionContext.window, header: L.chat.payStarsConfirmTitle, information: L.chat.payStarsConfirmText(peer.displayTitle, amount, amount, messageCountText), ok: L.chat.payStarsConfirmPay(messagesCount), option: L.chat.payStarsConfirmCheckbox, analyticsContext: analyticsContext, successHandler: { result in
                            guard let origin = resolveSendContext() else { return }
                            let presentation = origin.beginPresentation()
                            defer { presentation.end() }
                            if (context.starsContext.currentState?.balance.value ?? starsState.balance.value) >= starsPrice {
                                chatInteraction.update { $0.withUpdatedAlwaysPaidMessage(result == .thrid) }
                                if result == .thrid { FastSettings.toggleCofirmPaid(peer.id, price: starsPrice) }
                                enqueue(origin)
                            } else {
                                purchase(starsPrice, origin)
                            }
                        }, cancelHandler: {
                            guard let origin = resolveSendContext() else { return }
                            let presentation = origin.beginPresentation()
                            defer { presentation.end() }
                            recordingRequest?.step(.cancelConfirmation)
                            recordingRequest?.cancel()
                        }, dismissed: {
                            if !awaitingTopUp { recordingRequest?.end() }
                        })
                    } else if (context.starsContext.currentState?.balance.value ?? starsState.balance.value) >= starsPrice {
                        invoke()
                    } else if let origin = resolveSendContext() {
                        purchase(starsPrice, origin)
                    }
                } else {
                    invoke()
                }
            }

            chatInteraction.sendMediaWithJourney = { media, journey, analyticsContext in
                sendStoryMedia(media, journey, analyticsContext, nil)
            }
            chatInteraction.sendRecordingMediaWithAnalytics = { media, analyticsContext, request in
                sendStoryMedia(media, nil, analyticsContext, request)
            }

            let selectStoryAttachments: ([String]?, Bool, AnalyticsMediaJourney.Spec.EntryPoint) -> Void = { [weak self] exts, asMedia, entry in
                guard let self, !self.closed,
                      let peerId = self.interactions.presentation.entryId,
                      self.interactions.presentation.mediaCall == nil else { return }
                let analyticsContext = chatInteraction.peer.map { chatInteraction.captureAnalyticsContext(sourcePeerId: $0.id).restricting(peerId: peerId) } ?? Analytics.shared.unresolvedContext()
                let journey = chatInteraction.makeMediaAnalyticsJourney(context: analyticsContext, entry: entry, mode: asMedia ? .media : .file, source: .storiesViewer)
                let replyAction = self.interactions.captureReplyAction()
                let composerAction = chatInteraction.captureDeferredSendAction()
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
                filePanel(with: exts, canChooseDirectories: true, for: context.window, appearance: darkAppearance.appearance, analyticsContext: analyticsContext, cancelled: {
                    guard takeSelection() else { return }
                    let origin = chatInteraction.captureAnalyticsContext(inherited: analyticsContext).restricting(peerId: peerId)
                    journey?.restrict(to: origin)
                    journey?.cancel()
                }, completion: { result in
                    guard let result else {
                        if takeSelection() { journey?.discard() }
                        return
                    }
                    guard takeSelection() else { return }
                    let origin = chatInteraction.captureAnalyticsContext(inherited: analyticsContext).restricting(peerId: peerId)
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
                        chatInteraction.showPreviewSender(accepted.map(URL.init(fileURLWithPath:)), asMedia, nil, analyticsContext: origin, journey: journey)
                    }
                })
            }

            chatInteraction.attachFile = { _ in
                selectStoryAttachments(nil, false, .attachFile)
            }
            chatInteraction.attachPhotoOrVideo = { type in
                let exts: [String]
                switch type {
                case .photo?: exts = photoExts
                case .video?: exts = videoExts
                case nil: exts = mediaExts
                }
                selectStoryAttachments(exts, true, .attachPhotoVideo)
            }
        }
    }
}

final class StoryViewerStageView: Control {
    let ready: Promise<Bool> = Promise(false)
    var getReady: Signal<Bool, NoError> { ready.get() }
    var current: StoryListView?
    var storyContext: StoryContentContext?
    var storyViewList: EngineStoryViewListContext?
    var inputContextHelper: InputContextHelper!
    var makeParabollic = true

    var shouldPassThrough: ((NSPoint) -> Bool)?
    var onGeometryChanged: ((NSSize) -> Void)?
    var onScrollClose: (() -> Void)?
    var onScrollCloseReactions: ((Bool) -> Void)?
    var onScrollShowReactions: (() -> Void)?
    var onScrollHasReactions: (() -> Bool)?
    var onScrollTranslateReactions: ((CGFloat, Bool) -> Void)?

    private var arguments: StoryArguments?
    private let container = View()
    private var textInputSuggestionsView: InputSwapSuggestionsPanel?
    private var scrollDeltaX: CGFloat = 0
    private var scrollDeltaY: CGFloat = 0

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(container)
        updateLayout(size: frameRect.size, transition: .immediate)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        if shouldPassThrough?(local) == true {
            return nil
        }
        let hit = super.hitTest(point)
        if hit === self || hit === container || hit === current {
            return nil
        }
        return hit
    }

    func navigationTakesHit(at point: NSPoint, in view: LoomView) -> Bool {
        let location = view.convert(point, from: self)
        return ["prevButton", "nextButton"].contains { id in
            guard let target = view.element(id: id) else { return false }
            return view.rect(of: target).contains(location)
        }
    }

    var inputView: NSTextView? { current?.textView }
    var inputTextView: UITextView? { current?.inputTextView }

    var isInputFocused: Bool { arguments?.interaction.presentation.inputInFocus ?? false }
    var hasNextSlice: Bool { storyContext?.stateValue?.nextSlice != nil }
    var hasPrevSlice: Bool { storyContext?.stateValue?.previousSlice != nil }

    private var inTransition: Bool {
        get { arguments?.interaction.presentation.inTransition ?? false }
        set {
            arguments?.interaction.update { current in
                var current = current
                current._inTransition = newValue
                return current
            }
        }
    }

    func setArguments(_ arguments: StoryArguments?) {
        self.arguments = arguments
        current?.setArguments(arguments)
    }

    func update(context: any AccountContextProtocol, storyContext: StoryContentContext, initial: StoryInitialIndex?) {
        guard let state = storyContext.stateValue else { return }
        self.storyContext = storyContext

        let slice: StoryContentContextState.FocusedSlice?
        if let current = self.current {
            if state.slice?.peer.id == current.id {
                slice = state.slice
            } else if state.nextSlice?.peer.id == current.id {
                slice = state.nextSlice
            } else if state.previousSlice?.peer.id == current.id {
                slice = state.previousSlice
            } else {
                slice = nil
            }
            if let entry = slice {
                current.update(context: context, entry: entry)
            }
        }

        if self.current == nil, let entry = state.slice {
            let storyView = StoryListView(frame: bounds)
            storyView.setArguments(arguments)
            let entryId = entry.peer.id
            storyView.update(context: context, entry: entry)
            self.current = storyView
            container.addSubview(storyView)
            ready.set(storyView.getReady)
            _ = (getReady |> filter { $0 } |> take(1)).start(next: { [weak storyView] _ in
                storyView?.animateAppearing(from: initial?.takeControl?(entryId, initial?.messageId, entry.item.storyItem.id))
            })
        }
        updateLayout(size: frame.size, transition: .immediate)
    }

    func updateTextInputSuggestions(_ files: [TelegramMediaFile], chatInteraction: ChatInteraction, range: NSRange, animated: Bool) {
        if !files.isEmpty, let textView = current?.inputTextView {
            let context = chatInteraction.interactionContext
            let currentPanel: InputSwapSuggestionsPanel
            let isNew: Bool
            if let view = textInputSuggestionsView {
                currentPanel = view
                isNew = false
            } else {
                currentPanel = InputSwapSuggestionsPanel(inputView: textView, textContent: textView.scrollView.contentView, relativeView: self, window: context.window, context: context, presentation: darkAppearance, highlightRect: { [weak textView] range, whole in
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

    func processGroupResult(_ result: StoryListView.UpdateIndexResult, animated: Bool, bySwipe: Bool = false) {
        guard let context = arguments?.context, !inTransition else { return }

        let nextGroup: StoryContentContextState.FocusedSlice?
        switch result {
        case .invoked:
            nextGroup = nil
        case .moveNext:
            nextGroup = storyContext?.stateValue?.nextSlice
        case .moveBack:
            nextGroup = storyContext?.stateValue?.previousSlice
        }
        let isNext = result == .moveNext

        if nextGroup != nil || bySwipe {
            inTransition = true
            arguments?.interaction.flushPauses()

            let storyView = StoryListView(frame: bounds)
            storyView.setArguments(arguments)
            storyView.update(context: context, entry: nextGroup)

            let previous = current
            current = storyView
            if isNext {
                container.addSubview(storyView, positioned: .above, relativeTo: previous)
            } else {
                container.addSubview(storyView, positioned: .below, relativeTo: previous)
            }

            if let previous = previous {
                storyView.initAnimateTranslate(previous: previous, direction: isNext ? .left : .right)
                if !bySwipe {
                    storyView.translate(progress: 0, finish: true, completion: { [weak self] _, _ in
                        self?.storyContext?.navigate(navigation: .peer(result == .moveNext ? .next : .previous))
                        self?.inTransition = false
                    })
                }
            }
        }
    }

    private func returnGroupIndex(previous: StoryListView) {
        let cur = current
        current?.removeFromSuperview()
        current = previous
        container.addSubview(previous, positioned: .above, relativeTo: cur)
        arguments?.interaction.update { current in
            var current = current
            current._inTransition = false
            return current
        }
    }

    func playReaction(_ reaction: StoryReactionAction) {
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

        guard let icon = file, let current else { return }

        let overlay = View(frame: NSMakeRect(0, 0, 300, 300))
        overlay.isEventLess = true
        current.addSubview(overlay)
        overlay.center()
        overlay.setFrameOrigin(NSMakePoint(overlay.frame.minX, overlay.frame.minY - 50))

        let finish: () -> Void = { [weak overlay] in
            if let overlay {
                performSubviewRemoval(overlay, animated: true, scale: true)
            }
        }

        let parabollic = makeParabollic
        let play: (NSView, TelegramMediaFile) -> Void = { container, icon in
            let layer = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: icon.fileId.id, file: icon, emoji: ""), size: NSMakeSize(100, 100), playPolicy: .once)
            layer.isPlayable = true
            layer.frame = NSMakeRect((container.frame.width - layer.frame.width) / 2, (container.frame.height - layer.frame.height) / 2, layer.frame.width, layer.frame.height)
            container.layer?.addSublayer(layer)

            if let effectFileId {
                let player = CustomReactionEffectView(frame: NSMakeSize(600, 600).bounds, context: context, fileId: effectFileId)
                player.isEventLess = true
                player.triggerOnFinish = { [weak player] in
                    player?.removeFromSuperview()
                    finish()
                }
                player.frame = CGRect(origin: CGPoint(x: (container.frame.width - player.frame.width) / 2, y: (container.frame.height - player.frame.height) / 2), size: player.frame.size)
                container.addSubview(player)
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
                layer.animateScale(from: 0.1, to: 1, duration: 0.25)
            }
        }

        let layer = InlineStickerItemLayer(account: context.account, file: icon, size: NSMakeSize(50, 50))
        let completed: (Bool) -> Void = { [weak overlay] _ in
            DispatchQueue.main.async {
                NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .default)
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
            parabollicReactionAnimation(layer, fromPoint: from, toPoint: to, window: context.window, completion: completed)
        } else {
            completed(true)
        }
        makeParabollic = true
    }

    func like(_ like: StoryReactionAction) { current?.inputView.like(like, resetIfNeeded: false) }
    func zoomIn() { current?.zoomIn() }
    func zoomOut() { current?.zoomOut() }
    func resetInputView() { current?.resetInputView() }
    func showVoiceError() { current?.showVoiceError() }
    func showShareError() { current?.showShareError() }

    func animateDisappear(_ initialId: StoryInitialIndex?) {
        guard let current else { return }
        let control = current.id.flatMap { id in initialId?.takeControl?(id, initialId?.messageId, current.storyId?.base as? Int32) }
        current.animateDisappearing(to: control)
    }

    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        transition.updateFrame(view: container, frame: size.bounds)
        if let current {
            transition.updateFrame(view: current, frame: size.bounds)
            current.updateLayout(size: size, transition: transition)
        }
    }

    override func layout() {
        super.layout()
        updateLayout(size: frame.size, transition: .immediate)
        onGeometryChanged?(frame.size)
    }

    override func scrollWheel(with theEvent: NSEvent) {
        let result: StoryListView.UpdateIndexResult = scrollDeltaX > 0 ? .moveBack : .moveNext
        let value = min(abs(scrollDeltaX / 300), 1)

        let completeTransition: (Bool, StoryListView) -> Void = { [weak self] completed, previous in
            if !completed {
                self?.returnGroupIndex(previous: previous)
                switch result {
                case .moveBack:
                    if self?.hasPrevSlice == false, value > 0.5 {
                        self?.onScrollClose?()
                    }
                case .moveNext:
                    if self?.hasNextSlice == false, value > 0.5 {
                        self?.onScrollClose?()
                    }
                default:
                    break
                }
            } else {
                self?.inTransition = false
                switch result {
                case .moveBack:
                    self?.storyContext?.navigate(navigation: .peer(.previous))
                case .moveNext:
                    self?.storyContext?.navigate(navigation: .peer(.next))
                default:
                    break
                }
            }
        }

        if theEvent.phase == .began {
            guard !inTransition, current != nil else { return }
            let horizontalDelta = theEvent.scrollingDeltaX
            if horizontalDelta == 0 {
                scrollDeltaY = theEvent.scrollingDeltaY
                if scrollDeltaY != 0 {
                    inTransition = true
                }
            } else if onScrollHasReactions?() == true {
                onScrollCloseReactions?(false)
            } else if isInputFocused {
                resetInputView()
            } else {
                scrollDeltaX = horizontalDelta
                processGroupResult(horizontalDelta > 0 ? .moveBack : .moveNext, animated: true, bySwipe: true)
            }
        } else if theEvent.phase == .changed {
            guard scrollDeltaX != 0 || scrollDeltaY != 0 else { return }
            let previous = scrollDeltaX
            if scrollDeltaX > 0, scrollDeltaX + theEvent.scrollingDeltaX <= 0 {
                scrollDeltaX = 1
            } else if scrollDeltaX < 0, scrollDeltaX + theEvent.scrollingDeltaX >= 0 {
                scrollDeltaX = -1
            } else if scrollDeltaX != 0 {
                scrollDeltaX += theEvent.scrollingDeltaX
            }

            if scrollDeltaX == 0 {
                if scrollDeltaY > 0, scrollDeltaY + theEvent.scrollingDeltaY <= 0 {
                    scrollDeltaY = 1
                } else if scrollDeltaY < 0, scrollDeltaY + theEvent.scrollingDeltaY >= 0 {
                    scrollDeltaY = -1
                } else if scrollDeltaY != 0 {
                    scrollDeltaY += theEvent.scrollingDeltaY
                }
            }

            scrollDeltaX = min(max(scrollDeltaX, -300), 300)
            var autofinish = abs(abs(previous) - abs(scrollDeltaX)) > 60
            let delta: CGFloat
            let maxDelta: CGFloat = log(25.0)
            if scrollDeltaX > 0 {
                if !hasPrevSlice {
                    delta = log(scrollDeltaX) / maxDelta * 25
                    autofinish = false
                } else {
                    delta = scrollDeltaX
                }
            } else {
                if !hasNextSlice {
                    delta = -(log(abs(scrollDeltaX)) / maxDelta * 25)
                    autofinish = false
                } else {
                    delta = scrollDeltaX
                }
            }

            current?.translate(progress: min(abs(delta / 300), 1), finish: autofinish, completion: completeTransition)

            if scrollDeltaY != 0, let current {
                let dest: CGFloat = log(25)
                var dy: CGFloat = log(abs(scrollDeltaY)) / dest * 25
                if scrollDeltaY < 0 { dy = -dy }
                current.setFrameOrigin(NSMakePoint(current.frame.minX, dy))
                onScrollTranslateReactions?(dy, false)
            }
        } else if theEvent.phase == .ended || theEvent.phase == .cancelled {
            guard scrollDeltaX != 0 || scrollDeltaY != 0 else { return }
            if let current {
                current.change(pos: NSMakePoint(current.frame.minX, 0), animated: true)
                onScrollTranslateReactions?(0, true)
                if scrollDeltaY > 50 {
                    if inputView == window?.firstResponder {
                        if onScrollHasReactions?() == true {
                            onScrollCloseReactions?(false)
                        } else {
                            resetInputView()
                        }
                    } else {
                        onScrollClose?()
                    }
                } else if scrollDeltaY < -50 {
                    if let peerId = current.id, let story = current.story {
                        let peer = storyContext?.stateValue?.slice?.peer._asPeer()
                        if peerId == arguments?.context.peerId || peer?.isChannel == true {
                            arguments?.showViewers(story)
                        } else if current.hasInput {
                            window?.makeFirstResponder(inputView)
                            onScrollShowReactions?()
                            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .default)
                        }
                        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .default)
                    } else {
                        if onScrollHasReactions?() == true {
                            onScrollCloseReactions?(true)
                        } else if isInputFocused {
                            resetInputView()
                        } else if current.hasInput {
                            window?.makeFirstResponder(inputView)
                            onScrollShowReactions?()
                            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .default)
                        } else {
                            NSSound.beep()
                        }
                    }
                }
            }

            if scrollDeltaY != 0 {
                inTransition = false
            }

            let progress = value
            var cancelAnyway = false
            switch result {
            case .moveBack:
                if !hasPrevSlice, value > 0.5 { cancelAnyway = true }
            case .moveNext:
                if !hasNextSlice, value > 0.5 { cancelAnyway = true }
            default:
                break
            }

            current?.translate(progress: progress, finish: true, cancel: value < 0.5 || cancelAnyway, completion: completeTransition)
            scrollDeltaX = 0
            scrollDeltaY = 0
        }
    }
}

private final class StoryViewerStageControl: LoomNativeControl {
    let stageView: StoryViewerStageView
    var view: NSView { stageView }

    init(frame: NSRect) {
        self.stageView = StoryViewerStageView(frame: frame)
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
    }
}

private class StoryViewerOverlayControl: LoomNativeControl {
    let hostedView: NSView
    var view: NSView { hostedView }

    init(view: NSView) {
        self.hostedView = view
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
    }
}

private final class StoryViewerReactionsControl: StoryViewerOverlayControl, LoomNativeMotionControl {
    var appearanceSpringPivot: CGPoint? {
        CGPoint(x: floorToScreenPixels(view.bounds.width / 2), y: floorToScreenPixels(view.bounds.height / 2))
    }

    func move(to frame: CGRect, curve: LoomCurve?) {
        view.frame = frame
    }
}

private final class StoryViewerCompositeImageSource: LoomImageSource {
    private let primary: LoomImageSource
    private let fallback: LoomImageSource

    init(primary: LoomImageSource, fallback: LoomImageSource) {
        self.primary = primary
        self.fallback = fallback
    }

    func handles(_ name: String) -> Bool {
        primary.handles(name) || fallback.handles(name)
    }

    func appliesTransforms(_ name: String) -> Bool {
        primary.handles(name) ? primary.appliesTransforms(name) : fallback.appliesTransforms(name)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        primary.handles(name)
            ? primary.loadImage(name, size: size, scale: scale, update: update)
            : fallback.loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        primary.handles(name)
            ? primary.loadImage(name, size: size, scale: scale, options: options, update: update)
            : fallback.loadImage(name, size: size, scale: scale, options: options, update: update)
    }
}

private final class StoryViewerTooltipArtwork: LoomHostedLayer {
    let layer = CALayer()
    private let makeLayer: (CGSize, NSView?) -> CALayer?
    private weak var view: NSView?
    private var currentSize: CGSize = .zero

    init(_ makeLayer: @escaping (CGSize, NSView?) -> CALayer?) {
        self.makeLayer = makeLayer
    }

    func hosted(in view: NSView?) {
        self.view = view
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        guard size != currentSize, size.width > 0, size.height > 0 else { return }
        currentSize = size
        layer.sublayers?.forEach { $0.removeFromSuperlayer() }
        if let artwork = makeLayer(size, view) {
            artwork.frame = CGRect(origin: .zero, size: size)
            layer.addSublayer(artwork)
        }
    }
}

final class StoryViewerModalView: View {
    weak var scrollTarget: NSView?

    override func scrollWheel(with event: NSEvent) {
        if let scrollTarget {
            scrollTarget.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }
}

final class StoryViewerModalController: LoomModalController {
    weak var scrollTarget: NSView?
    var stageReady: Signal<Bool, NoError>?
    var replyResponder: (() -> NSResponder?)?
    var onWillDismiss: (() -> Void)?

    override func firstResponder() -> NSResponder? {
        replyResponder?()
    }

    override func becomeFirstResponder() -> Bool? {
        false
    }

    override func defaultInitializer() -> NSView {
        let root = StoryViewerModalView(frame: _frameRect)
        root.scrollTarget = scrollTarget
        return root
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        if let stageReady {
            ready.set(stageReady |> filter { $0 } |> take(1))
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        onWillDismiss?()
        super.viewWillDisappear(animated)
    }

    override var cornerRadius: CGFloat {
        return 0
    }

    override var isVisualEffectBackground: Bool {
        return true
    }
}
