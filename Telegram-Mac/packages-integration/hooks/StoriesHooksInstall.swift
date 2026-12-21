import Cocoa
import AppAnalytics
import LoomAppKit; import FoundationUtils
import Postbox
import TelegramCore
import SwiftSignalKit
import StoriesUI
import PreviewSenderUI
import TelegramCoreBackend
import ImageCanvasUI
import EntertainmentUI
import FeatureScreensUI
import TelegramContext
import TelegramTheme
import TelegramUtils
import CoreLocation
import MapKit
import TelegramMedia
import ChatModeTypes
import ChatUI
import TelegramHelpers
import InputDataUI
import InputView
import InputTextView
import LoomUI
import MediaRecorder
import StarsUI

extension ChatRecordingState: @retroactive StoryRecordingSession {
    public var isAudio: Bool { self is ChatRecordingAudioState }
    public var holdUpdates: Signal<Bool, NoError> { holdpromise.get() }
    public func setHold(_ value: Bool) { holdpromise.set(value) }
}

public extension StoryRecordingSession where Self: ChatRecordingState {
    var status: Signal<StoryRecordingStatus, NoError> {
        let updates: Signal<ChatRecordingStatus, NoError> = self.status
        return updates |> map { value in
            switch value {
            case let .paused(duration): return .paused(duration: duration)
            case let .recording(duration): return .recording(duration: duration)
            }
        }
    }
}

extension ChatDocumentPasteCoordinator: @retroactive StoryDocumentPasteCoordinator {
    public func paste(_ signal: Signal<RichTextPaste, NoError>, chatSession: any StoryChatSession, completion: @escaping (RichTextPaste, (Updated_ChatTextInputState) -> Void) -> Void) {
        guard let interaction = chatSession.underlyingObject as? ChatInteraction else { return }
        paste(signal, interaction: interaction, completion: completion)
    }
}

private final class StoryCaptionSuggestionsHostImpl: StoryCaptionSuggestionsHost {
    private let helper: InputContextHelper

    init(context: any AccountContextProtocol, getHeight: @escaping () -> CGFloat, onSelectPeer: @escaping (Peer) -> Void) {
        let interaction = ChatInteraction(chatLocation: .peer(context.peerId), context: context)
        interaction.movePeerToInput = onSelectPeer
        let helper = InputContextHelper(chatInteraction: interaction)
        helper.getHeight = getHeight
        self.helper = helper
    }

    func updateLayoutIfVisible(animated: Bool) {
        if helper.accessoryView != nil { helper.updateLayout(animated: animated) }
    }

    func showMentions(_ peers: [Peer], in view: NSView, relativeView: NSView, animated: Bool) {
        helper.context(with: peers.isEmpty ? nil : .mentions(peers), for: view, relativeView: relativeView, animated: animated)
    }

    func dismiss(in view: NSView?, relativeView: NSView) {
        helper.viewWillRemove()
        if let view { helper.context(with: nil, for: view, relativeView: relativeView, animated: false) }
    }
}

extension LoomDocumentModalView.HostedControl: @retroactive StoryReactionsListHost {
    public func invokeFirst() {
        ContextAddReactionsListView.owner(of: view)?.invokeFirst()
    }
}

private final class StoryChatSessionAdapter: StoryChatSession {
    let chatInteraction: ChatInteraction
    private let inputContextHelper: InputContextHelper
    private let contextQuery = ChatContextQuerySubscription()

    var underlyingObject: AnyObject { chatInteraction }
    var interactionContext: any AccountContextProtocol { chatInteraction.interactionContext }
    var peer: Peer? { chatInteraction.peer }
    var peerId: PeerId { chatInteraction.peerId }
    var sendPaidMessageStars: StarsAmount? { chatInteraction.presentation.sendPaidMessageStars }
    var starsState: StarsContext.State? { chatInteraction.presentation.starsState }
    var alwaysPaidMessage: Bool { chatInteraction.presentation.alwaysPaidMessage }

    var onToggleSendAs: ((PeerId) -> Void)?
    var onSendAppFile: ((TelegramMediaFile, AnalyticsContext?, AnalyticsStickerSendRequest?) -> Void)?
    var onSendPlainText: ((String) -> Void)?
    var onAppendAttributedText: ((Updated_ChatTextInputState) -> Void)?
    var onPresentPreviewSenderWithJourney: (([URL], Bool, Updated_ChatTextInputState?, AnalyticsContext?, AnalyticsMediaJourney?) -> Void)?
    var onSendMediasWithAnalytics: (([Media], ChatTextInputState, Bool, ChatTextInputState?, Bool, Date?, Bool, AvailableMessageEffects.MessageEffect?, Bool, AnalyticsMediaSubmission?, Int, Set<Int>) -> Void)?
    var onSendMediaWithJourney: (([MediaSenderContainer], AnalyticsMediaJourney?, AnalyticsContext?) -> Void)?
    var onSendRecordingMediaWithAnalytics: (([MediaSenderContainer], AnalyticsContext?, AnalyticsRecordingRequest?) -> Void)?
    var onAttachFile: (() -> Void)?
    var onAttachPhotoOrVideo: ((StoryAttachMediaType?) -> Void)?
    var onInputContextDidScroll: (() -> Void)?
    var onInputStateChanged: ((ChatTextInputState, Bool, SlowMode?, Bool, Bool) -> Void)?

    init(context: any AccountContextProtocol, origin: AnalyticsContext) {
        let interaction = ChatInteraction(chatLocation: .peer(PeerId(0)), context: context)
        interaction.inheritedAnalyticsContext = origin
        let helper = InputContextHelper(chatInteraction: interaction)
        self.chatInteraction = interaction
        self.inputContextHelper = helper

        helper.didScroll = { [weak self] in self?.onInputContextDidScroll?() }
        interaction.toggleSendAs = { [weak self] peerId in self?.onToggleSendAs?(peerId) }
        interaction.sendAppFile = { [weak self] file, _, _, _, _, _, _ in self?.onSendAppFile?(file, nil, nil) }
        interaction.sendCreatedStickerWithAnalytics = { [weak self] file, analyticsContext, request in
            self?.onSendAppFile?(file, analyticsContext, request)
        }
        interaction.sendAppFileWithContext = { [weak self] file, _, _, _, _, _, _, analyticsContext in
            self?.onSendAppFile?(file, analyticsContext, nil)
        }
        interaction.sendPlainText = { [weak self] text in self?.onSendPlainText?(text) }
        interaction.appendAttributedText = { [weak self] attr in self?.onAppendAttributedText?(attr) }
        interaction.presentPreviewSender = { [weak interaction] urls, asMedia, caption, analyticsContext in
            interaction?.showPreviewSender(urls, asMedia, caption, analyticsContext: analyticsContext, journey: nil)
        }
        interaction.presentPreviewSenderWithJourney = { [weak self] urls, asMedia, caption, inheritedContext, journey in
            self?.onPresentPreviewSenderWithJourney?(urls, asMedia, caption, inheritedContext, journey)
        }
        interaction.sendMessageWithAnalytics = { _, _, _, submission, part in submission?.skip(part: part) }
        interaction.sendMedias = { [weak interaction] medias, caption, isCollage, additionText, silent, atDate, isSpoiler, messageEffect, leadingText in
            interaction?.sendMediasObserved(medias, caption, isCollage, additionText, silent, atDate, isSpoiler, messageEffect, leadingText, submission: nil, part: 0)
        }
        interaction.sendMediasWithAnalytics = { [weak self] medias, caption, isCollage, additionText, silent, atDate, isSpoiler, messageEffect, leadingText, submission, part, spoilerIndices in
            self?.onSendMediasWithAnalytics?(medias, caption, isCollage, additionText, silent, atDate?.date, isSpoiler, messageEffect, leadingText, submission, part, spoilerIndices)
        }
        interaction.sendMedia = { [weak interaction] container in interaction?.sendMediaObserved(container, journey: nil) }
        interaction.sendMediaWithJourney = { [weak self] media, journey, analyticsContext in
            self?.onSendMediaWithJourney?(media, journey, analyticsContext)
        }
        interaction.sendRecordingMediaWithAnalytics = { [weak self] media, analyticsContext, request in
            self?.onSendRecordingMediaWithAnalytics?(media, analyticsContext, request)
        }
        interaction.attachFile = { [weak self] _ in self?.onAttachFile?() }
        interaction.attachPhotoOrVideo = { [weak self] type in
            let mapped: StoryAttachMediaType?
            switch type {
            case .photo?: mapped = .photo
            case .video?: mapped = .video
            case nil: mapped = nil
            }
            self?.onAttachPhotoOrVideo?(mapped)
        }
    }

    func startObservingInput() -> Disposable {
        var previousInput = chatInteraction.presentation
        let inputUpdates = chatInteraction.presentationUpdates |> distinctUntilChanged(isEqual: { lhs, rhs in
            let lhs = lhs.value
            let rhs = rhs.value
            return lhs.effectiveInput == rhs.effectiveInput && lhs.isEmojiSection == rhs.isEmojiSection
                && lhs.inputQueryResult == rhs.inputQueryResult && lhs.state == rhs.state && lhs.slowMode == rhs.slowMode
        }) |> deliverOnMainQueue
        return inputUpdates.start(next: { [weak self] update in
            guard let self else { return }
            let oldValue = previousInput
            previousInput = update.value
            guard update.value != oldValue else { return }
            let value = update.value
            let animated = update.animated
            if value.inputQueryResult != oldValue.inputQueryResult || value.effectiveInput != oldValue.effectiveInput || value.state != oldValue.state {
                let query = contextQueryResultStateForChatInterfacePresentationState(value, context: self.chatInteraction.interactionContext, currentQuery: self.contextQuery.current)
                self.contextQuery.subscribe(query) { [weak self] transform in
                    self?.chatInteraction.update(animated: animated) { $0.updatedInputQueryResult(transform) }
                }
            }
            self.onInputStateChanged?(value.effectiveInput, value.isEmojiSection, value.slowMode, value.inputQueryResult != oldValue.inputQueryResult, animated)
        })
    }

    func setAlwaysPaidMessage(_ value: Bool) { chatInteraction.update { $0.withUpdatedAlwaysPaidMessage(value) } }

    func setStarsState(_ state: StarsContext.State?) { chatInteraction.update { $0.withUpdatedStarsState(state) } }

    func updateStoryPeer(_ peer: Peer?, paidMessage: StarsAmount?, alwaysPaidMessage: Bool, slowModeTimeout: Int32?, slowModeValidUntil: Int32?, timestamp: Int32) {
        chatInteraction.update { current in
            var current = current.updatedPeer { _ in peer }
            if peer != nil {
                current = current.withUpdatedSendPaidMessageStars(paidMessage).withUpdatedAlwaysPaidMessage(alwaysPaidMessage)
            }
            return current.updateSlowMode { value in
                guard slowModeTimeout != nil else { return nil }
                let mode = (value ?? SlowMode()).withUpdatedValidUntil(slowModeValidUntil)
                guard let until = slowModeValidUntil else { return mode }
                return mode.withUpdatedTimeout(until > timestamp ? until - timestamp : nil)
            }
        }
    }

    func updateEffectiveInputState(_ state: ChatTextInputState) { chatInteraction.update { $0.withUpdatedEffectiveInputState(state) } }

    func setSelectionState(active: Bool) {
        chatInteraction.update { active ? $0.withSelectionState() : $0.withoutSelectionState() }
    }

    func appendText(_ text: Updated_ChatTextInputState) { chatInteraction.appendText(text) }

    func clean() {
        contextQuery.cancel()
        chatInteraction.endEmbeddedSession()
    }

    func invalidateDocumentPastes() { chatInteraction.invalidateDocumentPastes() }

    func captureDeferredSendAction() -> StoryDeferredSendAction {
        let action = chatInteraction.captureDeferredSendAction()
        return StoryDeferredSendAction(isAvailable: { action.isAvailable }, takeIfCurrent: { action.takeIfCurrent() })
    }

    func captureAnalyticsContext(inherited: AnalyticsContext?, sourcePeerId: PeerId?) -> AnalyticsContext {
        if let inherited { return chatInteraction.captureAnalyticsContext(inherited: inherited) }
        return chatInteraction.captureAnalyticsContext(sourcePeerId: sourcePeerId)
    }

    func makeMediaAnalyticsJourney(context: AnalyticsContext, entry: AnalyticsMediaJourney.Spec.EntryPoint, mode: AnalyticsMediaJourney.Spec.MediaMode) -> AnalyticsMediaJourney? {
        chatInteraction.makeMediaAnalyticsJourney(context: context, entry: entry, mode: mode, source: .storiesViewer)
    }

    func showPreviewSender(_ urls: [URL], asMedia: Bool, caption: Updated_ChatTextInputState?, analyticsContext: AnalyticsContext?, journey: AnalyticsMediaJourney?) {
        chatInteraction.showPreviewSender(urls, asMedia, caption, analyticsContext: analyticsContext, journey: journey)
    }

    func sendMediaObserved(_ medias: [MediaSenderContainer], analyticsContext: AnalyticsContext?) {
        chatInteraction.sendMediaObserved(medias, journey: nil, analyticsContext: analyticsContext)
    }

    func sendRecordingMediaObserved(_ medias: [MediaSenderContainer], analyticsContext: AnalyticsContext?, request: AnalyticsRecordingRequest?) {
        chatInteraction.sendRecordingMediaObserved(medias, analyticsContext: analyticsContext ?? Analytics.shared.unresolvedContext(), request: request)
    }

    func attachFile() { onAttachFile?() }

    func attachPhotoOrVideo(_ type: StoryAttachMediaType?) { onAttachPhotoOrVideo?(type) }

    func processPasteboard(_ pasteboard: PlatformPasteboard, window: Window) -> Bool {
        InputPasteboardParser.proccess(pasteboard: pasteboard, chatInteraction: chatInteraction, window: window)
    }

    func updateInputContext(in container: NSView, relativeView: NSView, animated: Bool, updatedSize: @escaping (NSSize, Bool) -> Void, onDisappear: @escaping () -> Void) {
        inputContextHelper.updatedSize = updatedSize
        inputContextHelper.getHeight = { 150 }
        inputContextHelper.onDisappear = onDisappear
        inputContextHelper.context(with: chatInteraction.presentation.inputQueryResult, for: container, relativeView: relativeView, position: .above, animated: animated)
    }
}

private func openStoryChatImpl(_ context: any AccountContextProtocol, peerId: PeerId, messageId: MessageId?, initial: ChatInitialAction?) {
    guard let context = context as? AccountContext else { return }
    let controller = ChatController.binding(context.bindings.rootNavigation().controller)
    if controller?.chatLocation.peerId != peerId {
        context.bindings.rootNavigation().push(ChatController.makePage(context: context, chatLocation: .peer(peerId), focusTarget: .init(messageId: messageId), initialAction: initial))
    } else {
        if let target = ChatFocusTarget(messageId: messageId) { controller?.chatInteraction.focusMessageId(nil, target, .CenterEmpty) }
    }
}

private final class StoryEntertainmentHostImpl: StoryEntertainmentHost {
    let entertainmentController: LoomScreenHost
    let emojiController: LoomScreenHost?
    let emojiPanel = EmojiesPanel()

    init(context: AccountContext, size: NSSize, presentation: TelegramPresentationTheme, analyticsContext: AnalyticsContext) {
        self.entertainmentController = EntertainmentPanel.make(size: size, context: context, mode: .stories, presentation: presentation)
        self.emojiController = EmojiesController(context, panel: emojiPanel, presentation: presentation, glassSurface: true)
        self.entertainmentController.analyticsContext = analyticsContext
        self.emojiController?.analyticsContext = analyticsContext
    }

    func update(chatInteraction: AnyObject) {
        guard let chatInteraction = chatInteraction as? ChatInteraction else { return }
        EntertainmentPanel.binding(entertainmentController)?.update(with: chatInteraction)
    }

    func updateEmojiPanel(chatInteraction: AnyObject) {
        guard let chatInteraction = chatInteraction as? ChatInteraction else { return }
        emojiPanel.update(with: EntertainmentPanel.binding(entertainmentController)?.interactions, chatInteraction: chatInteraction)
    }
}

extension AppEmojiPicker: StoryEmojiPopoverHost {
    func show(for anchor: LoomPresentationHost, insert: @escaping (Updated_ChatTextInputState) -> Void) {
        interactions.sendEmoji = { text, _ in insert(Updated_ChatTextInputState(string: text)) }
        interactions.sendAnimatedEmoji = { sticker, _, _, _, _ in
            let file = sticker.file._parse()
            insert(.animated(file, text: (file.customEmojiText ?? file.stickerText ?? clown).fixed))
        }
        panel.update(with: interactions, chatInteraction: chatInteraction)
        LoomPopovers.show(controller, for: anchor)
    }
}

func installStoriesUIHooks() {
    var hooks = StoriesHooks(
        executeInAppLink: { link, afterComplete in execute(inapp: link as! inAppLink, afterComplete: afterComplete) }
    )
    hooks.storyMedia = { context, input in
        guard let context = context as? AccountContext else { return nil }
        return context.loomAppData.storyMedia(peerId: input.peerId, archived: input.archived, panel: input.panel,
            bar: input.bar, albums: input.albums, grid: input.grid, tiles: input.tiles, pending: input.pending, setPinned: input.setPinned,
            archiveSelected: input.archiveSelected, deleteToken: input.deleteToken, deleteSelection: input.deleteSelection,
            mutationToken: input.mutationToken, deleteAlbum: input.deleteAlbum, reorderAlbums: input.reorderAlbums,
            storyAction: input.storyAction, list: input.list)
    }
    hooks.storyPost = { context, input in
        guard let context = context as? AccountContext else { return nil }
        return context.loomAppData.storyPost(mode: input.mode, author: input.author, story: input.story, premium: context.isPremium,
            count: input.count, peerRecord: input.peerRecord, compactTitle: { $0._asPeer().compactDisplayTitle }, kind: {
                let peer = $0._asPeer()
                return peer.isUser ? "user" : peer.isGroup || peer.isSupergroup ? "group" : "channel"
            }, updateAvatars: input.updateAvatars, showBoost: input.showBoost, repostMedia: input.repostMedia, rewrite: input.rewrite, prepare: input.prepare)
    }
    hooks.storyViewers = { context, input in
        guard let context = context as? AccountContext else { return nil }
        return context.loomAppData.storyViewers(peerId: input.peerId, story: input.story, isChannel: input.isChannel, premium: context.isPremium, timestamp: Int(context.timestamp), list: input.list, images: input.images, visible: input.visible, storyBlocks: { [weak context] in context?.storiesBlockedPeersContext }, name: { $0.compactDisplayTitle })
    }
    hooks.resolveStory = { ($0 as? AccountContext)?.loomAppData.resolveStory($1) ?? .single(nil) }
    hooks.storyViewer = { context, state, dispatch in (context as? AccountContext)?.loomAppData.storyViewer(state: state, dispatch: dispatch) }
    hooks.storyEditor = { context, state, peers in (context as? AccountContext)?.loomAppData.storyEditor(state: state, peers: peers) }
    hooks.storySearch = { context, source, existing, tiles in
        (context as? AccountContext)?.loomAppData.storySearch(source: source, existing: existing, tiles: tiles)
    }
    hooks.storyAlbum = { context, input in
        (context as? AccountContext)?.loomAppData.storyAlbum(peerId: input.peerId, folderId: input.folderId, list: input.list, album: input.album, tiles: input.tiles, submit: input.submit)
    }
    hooks.makeStoryCameraInset = { photo, frame, referenceSize in
        EditImageCanvasEntity.cameraInset(photo, frame: frame, referenceSize: referenceSize).map {
            RetainedStoryCanvasEdits(paintings: [], entities: [$0])
        }
    }
    hooks.restoreStoryCanvas = { data in
        let restored = try EditImageCanvasArchive.decode(data)
        return RetainedStoryCanvasEdits(paintings: restored.paintings, entities: restored.entities)
    }
    hooks.reverseGeocodeCityStreet = { latitude, longitude in
        return reverseGeocodeLocation(latitude: latitude, longitude: longitude) |> map { ($0?.city, $0?.street) }
    }
    hooks.configureLocationPinMap = { map, coordinate in
        map.register(LocationPinAnnotationView.self, forAnnotationViewWithReuseIdentifier: LocationPinAnnotationView.reuseIdentifier)
        map.focusVenue(at: coordinate)
    }
    hooks.dequeueLocationPinView = { mapView, annotation in
        return mapView.dequeueReusableAnnotationView(withIdentifier: LocationPinAnnotationView.reuseIdentifier, for: annotation)
    }
    hooks.fixUndefinedEmojies = { text, entities in fixingUndefinedEmojies(text, entities: entities) }
    hooks.selectStoryPrivacyPeers = { window, context, title, presentation, selectedPeerIds in
        LoomPeerPicker.present(window: window, context: context, title: title, source: .contacts(settings: [.contacts, .remote, .excludeBots]), selectedPeerIds: selectedPeerIds, presentation: presentation)
    }
    hooks.makeStoryEntertainment = { context, size, presentation, analyticsContext in
        guard let context = context as? AccountContext else { return nil }
        return StoryEntertainmentHostImpl(context: context, size: size, presentation: presentation, analyticsContext: analyticsContext)
    }
    hooks.makeStoryEmojiPopover = { context, presentation in
        AppEmojiPicker(context, presentation: presentation, glassSurface: true)
    }
    hooks.showStoryReactionsWindow = { context, peerId, selectedItems, view, presentation, name, react, onClose in
        guard let view = view as? LoomView, let source = ContextAddReactionsListView.stickerFrameSource(for: view) else { onClose(); return }
        let mapped: [EmojiesSectionRowItem.SelectedItem] = selectedItems.map { item in
            switch item {
            case let .builtin(emoji): return .init(source: .builtin(emoji), type: .transparent)
            case let .custom(fileId): return .init(source: .custom(fileId), type: .transparent)
            }
        }
        let window = ReactionsWindowController(context, peerId: peerId, selectedItems: mapped, react: { sticker, fromRect in
            react(sticker.file._parse(), fromRect)
        }, onClose: onClose, presentation: presentation, name: name)
        window.show(source)
    }
    hooks.animatedEmojies = { context, emojis in context.diceCache.animatedEmojies(for: Set(emojis)) }
    hooks.emojiesReactions = { context, count in context.diceCache.emojies_reactions(count) }
    hooks.startStoryRecording = { context, analyticsContext, journey, isAudio, autohold, sendMedia, sendRecordingMedia, resetState in
        let state: ChatRecordingState = isAudio ? ChatRecordingAudioState(context: context, liveUpload: false, autohold: autohold) : ChatRecordingVideoState(context: context, liveUpload: false, autohold: autohold)
        state.inheritAnalyticsContext(analyticsContext)
        state.analyticsRecordingJourney = journey
        if let video = state as? ChatRecordingVideoState {
            guard VideoRecorderPresentationHooks.shared.present(context, video, sendMedia, sendRecordingMedia, resetState) != nil else { return nil }
        } else {
            state.start()
        }
        return state
    }
    hooks.closeStoryVideoRecorder = { VideoRecorderPresentationHooks.shared.closeModal() }
    hooks.showStarsTopupPurchase = { context, peer, value, window in
        showStarsTopup(context: context, source: .purchase(peer, value), for: window)
    }
    hooks.makeStoryChatSession = { context, origin in StoryChatSessionAdapter(context: context, origin: origin) }
    hooks.makeStoryCaptionSuggestions = { context, getHeight, onSelectPeer in
        StoryCaptionSuggestionsHostImpl(context: context, getHeight: getHeight, onSelectPeer: onSelectPeer)
    }
    hooks.makeStorySendAsView = { session in
        guard let interaction = session.underlyingObject as? ChatInteraction,
              let model = ChatInputSendAsModel(chatInteraction: interaction, standaloneSize: NSSize(width: 40, height: 40)) else { return nil }
        model.setVisible(true, animated: false)
        guard let view = model.screen.view as? LoomView else { return nil }
        return (view, { peers, peerId, session, animated, photoSize in
            guard let interaction = session.underlyingObject as? ChatInteraction else { return }
            model.menuPresentation = darkAppearance
            model.update(peers, currentPeerId: peerId, chatInteraction: interaction, animated: animated, photoSize: photoSize)
        })
    }
    hooks.makeStoryDocumentPasteCoordinator = {
        ChatDocumentPasteCoordinator()
    }
    hooks.pasteboardRichText = InputPasteboardParser.richText
    hooks.makeStoryReactionsList = { context, available, maxCount, allowToAll, presentation, add, reveal in
        let width = ContextAddReactionsListView.width(for: available.count, maxCount: maxCount, allowToAll: allowToAll)
        let rect = NSMakeRect(0, 0, width + 20 + (allowToAll ? 0 : 20), 40 + 20)
        let panel = MenuPanelWindow(contentRect: rect, styleMask: [.fullSizeContentView], backing: .buffered, defer: false)
        let revealHandler: ((StickerFrameSource) -> Void)? = reveal.map { reveal in { source in reveal(source.view) } }
        let view = ContextAddReactionsListView.make(frame: rect, context: context, list: available, add: { value, _, fromRect in
            add(value, fromRect)
        }, revealReactions: revealHandler, presentation: presentation, hasBubble: false, aboveText: nil)
        return (panel, LoomDocumentModalView.HostedControl(view: view))
    }
    hooks.makeSeenPeerMenuItem = { title, peer, context, handler in
        ReactionPeerMenu(title: title, handler: handler, peer: peer, context: context, reaction: nil, destination: .common)
    }
    hooks.openStoryChat = openStoryChatImpl(_:peerId:messageId:initial:)
    hooks.bindPreviewSendValidation = { AttachmentComposer.bindSendSourceValidation($1, to: $0) }
    hooks.attachPreviewJourney = { AttachmentComposer.attachJourney($1, to: $0) }
    StoriesHooks.install(hooks)
}

func makeStoryCanvasController(context: any AccountContextProtocol, image: CGImage, setup: StoryCanvasSetup, previous: (any StoryCanvasEdits)?, apply: @escaping ((any StoryCanvasEdits)?) -> Void, cancel: @escaping () -> Void) -> LoomScreenHost? {
    let previous = previous as? RetainedStoryCanvasEdits
    let referenceSize = CGSize(width: image.width, height: image.height)
    var entities = previous?.entities.map { $0.cameraInsetFitted(to: referenceSize) } ?? []
    if let legacyLink = setup.legacyLink {
        entities.append(EditImageCanvasLink.migrate(url: legacyLink.url, title: legacyLink.title, coordinates: legacyLink.area.coordinates,
            referenceSize: CGSize(width: image.width, height: image.height)))
    }
    var applied = false
    var options = EditImageCanvasOptions(embeddedInStory: true, storyPreviewFrame: setup.previewFrame, alone: true)
    options.pickStoryLocation = { window, previous, completion in
        let coordinate = previous.map { CLLocationCoordinate2D(latitude: $0.venue.latitude, longitude: $0.venue.longitude) } ?? setup.sourceLocation
        let selection: (MediaArea.Venue, String, String?) -> Void = { completion(EditImageCanvasLocation(venue: $0, title: $1, countryCode: $2)) }
        LoomScreens.present("location.picker", context: context, native: ["destination": SelectLocationDestination.story(coordinate), "story": selection], window: window)
    }
    let defaultLimit = EngineConfiguration.UserLimits.defaultValue.maxStoriesLinksCount
    let configuredLimit = context.appConfiguration.data?["stories_area_url_max"] as? Double
    if let configuredLimit, configuredLimit.isFinite, configuredLimit >= 0, configuredLimit <= Double(Int32.max) {
        options.maximumStoryLinks = Int(configuredLimit)
    } else { options.maximumStoryLinks = Int(defaultLimit) }
    options.pickStoryLink = { window, existing, completion in
        guard existing != nil || context.isPremium else {
            AppActions.perform(.featureShowPremiumBoarding, context, (window, nil, false, theme, nil))
            return
        }
        LoomScreens.present(StoryLinkPickerController(context: context, existing: existing, completion: completion), for: window)
    }
    let reactionLimitKey = "stories_suggested_reactions_limit_" + (context.isPremium ? "premium" : "default")
    let reactionLimit = context.appConfiguration.data?[reactionLimitKey] as? Double
    if let reactionLimit, reactionLimit.isFinite, reactionLimit >= 0, reactionLimit <= Double(Int32.max) {
        options.maximumStoryReactions = Int(reactionLimit)
    } else { options.maximumStoryReactions = Int(EngineConfiguration.UserLimits.defaultValue.maxStoriesSuggestedReactions) }
    options.makeStoryReactionPicker = { current, completion in
        return storyReactionPicker(context: context as! AccountContext, current: current, completion: completion)
    }
    switch setup.tool {
    case .draw: break
    case .text: options.initialTool = .text
    case .stickers: options.initialTool = .stickers
    case .link: options.initialTool = .link
    case let .preview(point): options.initialTool = .storyPreview(point)
    }
    return LoomScreens.controller("media.image_canvas", context: context, native: ["image": image, "actions": previous?.paintings ?? [], "entities": entities,
        "updated": { (paintings: [EditImageDrawTouch], entities: [EditImageCanvasEntity]) in
            applied = true
            apply(paintings.isEmpty && entities.isEmpty ? nil : RetainedStoryCanvasEdits(paintings: paintings, entities: entities))
        }, "close": {
            if !applied { cancel() }
        }, "options": options]) as? LoomScreenHost
}

private final class RetainedStoryCanvasEdits: StoryCameraInsetEdits {
    let paintings: [EditImageDrawTouch]
    let entities: [EditImageCanvasEntity]
    private let edits: EditedImageData

    init(paintings: [EditImageDrawTouch], entities: [EditImageCanvasEntity], forPosting: Bool = false) {
        self.paintings = paintings
        self.entities = entities
        self.mediaAreas = entities.compactMap(\.storyMediaArea)
        let rendered = forPosting ? entities.filter { !$0.drawsInStoryViewer } : entities
        self.edits = EditedImageData(originalUrl: FileManager.default.temporaryDirectory, paintings: paintings, entities: rendered)
    }

    func forPosting() -> any StoryCanvasEdits {
        guard entities.contains(where: \.drawsInStoryViewer) else { return self }
        return RetainedStoryCanvasEdits(paintings: paintings, entities: entities, forPosting: true)
    }

    func cameraInset(at point: CGPoint) -> StoryCameraInsetTransform? {
        guard let entity = entities.last(where: { $0.containsStoryPoint(point) }),
              case let .sticker(sticker) = entity.content, sticker.isCameraInset else { return nil }
        let size = entity.referenceSize
        guard size.width > 0, size.height > 0 else { return nil }
        return StoryCameraInsetTransform(id: entity.id,
            center: CGPoint(x: entity.position.x / size.width, y: entity.position.y / size.height),
            widthFraction: sticker.baseSize.width * entity.scale / size.width, rotation: entity.rotation)
    }

    func placingCameraInset(_ transform: StoryCameraInsetTransform) -> any StoryCanvasEdits {
        var entities = self.entities
        guard let index = entities.firstIndex(where: { $0.id == transform.id }),
              case let .sticker(sticker) = entities[index].content, sticker.isCameraInset, sticker.baseSize.width > 0 else { return self }
        let size = entities[index].referenceSize
        entities[index].position = CGPoint(x: transform.center.x * size.width, y: transform.center.y * size.height)
        entities[index].scale = transform.widthFraction * size.width / sticker.baseSize.width
        entities[index].rotation = transform.rotation
        return RetainedStoryCanvasEdits(paintings: paintings, entities: entities)
    }

    var hasAnimation: Bool { edits.hasAnimatedStickers }
    let mediaAreas: [MediaArea]

    func archive() throws -> Data { try EditImageCanvasArchive.encode(paintings: paintings, entities: entities) }

    func renderPhoto(_ image: CGImage) -> CGImage { edits.makeImage(image, interface: false) }

    func videoOverlay(size: CGSize) -> ((Double) -> CGImage?)? { edits.videoOverlay(size: size) }

    func animatedPhotoFrames(_ image: CGImage) -> ((Double) -> CGImage?)? { edits.videoOverlay(base: image) }

    func renderAnimatedPhoto(_ image: CGImage) -> Signal<URL?, NoError> { edits.renderAnimatedPhoto(image) }
}

private func storyReactionArtwork(account: Account, reaction: MessageReaction.Reaction, file: TelegramMediaFile) -> Signal<EditImageCanvasReaction?, NoError> {
    return imageCanvasStickerPreview(account: account, file: file, size: CGSize(width: 384, height: 384))
        |> timeout(5, queue: .mainQueue(), alternate: .single(nil))
        |> map { image in
            var resolved = image
            if resolved == nil, case let .builtin(value) = reaction { resolved = editImageCanvasEmojiImage(value) }
            return resolved.map { EditImageCanvasReaction(reaction: reaction, image: $0, isTemplate: file.isCustomTemplateEmoji) }
        }
}

private func storyReactionPicker(context: AccountContext, current: MessageReaction.Reaction,
                                 completion: @escaping (EditImageCanvasReaction) -> Void) -> LoomScreenHost? {
    let selection: EmojiesSectionRowItem.SelectedItem.Source?
    switch current {
    case let .builtin(value): selection = .builtin(value)
    case let .custom(fileId): selection = .custom(fileId)
    case .stars: selection = nil
    }
    let panel = EmojiesPanel(selectedItems: selection.map { [.init(source: $0, type: .normal)] } ?? [])
    guard let picker = EmojiesController(context, mode: .reactions, panel: panel) else { return nil }
    let interactions = EntertainmentInteractions(.emoji, peerId: context.peerId)
    let request = MetaDisposable()
    let visibility = picker.viewOnStage |> deliverOnMainQueue
    let disposables = DisposableSet()
    disposables.add(request)
    disposables.add(visibility.start(next: { shown in
        if !shown { request.set(nil) }
    }))
    picker.onDeinit = { disposables.dispose() }
    interactions.sendAnimatedEmoji = { [weak picker] item, _, _, _, _ in
        let file = item.file._parse()
        let result = context.engine.stickers.availableReactions()
            |> take(1)
            |> deliverOnMainQueue
            |> mapToSignal { reactions -> Signal<EditImageCanvasReaction?, NoError> in
                let builtin = reactions?.reactions.first { $0.selectAnimation.fileId == file.fileId }
                let reaction: MessageReaction.Reaction
                if let builtin {
                    reaction = builtin.value
                } else if file.isCustomEmoji {
                    guard context.isPremium else {
                        picker?.closePopover()
                        AppActions.perform(.featureShowPremiumBoarding, context, (context.window, .premiumStickers, false, nil, nil))
                        return .complete()
                    }
                    reaction = .custom(file.fileId.id)
                } else { return .single(nil) }
                return storyReactionArtwork(account: context.account, reaction: reaction, file: builtin?.staticIcon._parse() ?? file)
            } |> deliverOnMainQueue
        request.set(result.start(next: { [weak picker] selected in
            guard let picker, picker.popover?.isShown == true else { return }
            if let selected {
                picker.closePopover()
                completion(selected)
            } else if let window = picker.window { LoomAppUI.toast(L.storiesHooksInstall.reactionLoadFailed, for: window) }
        }))
    }
    panel.update(with: interactions, chatInteraction: ChatInteraction(chatLocation: .peer(context.peerId), context: context))
    return picker
}
