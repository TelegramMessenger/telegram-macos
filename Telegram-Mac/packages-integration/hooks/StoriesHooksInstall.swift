import Cocoa
import AppAnalytics
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import StoriesUI
import AlertsUI
import AvatarEditorUI
import ImageCanvasUI
import EntertainmentUI
import FilePanels
import InlineStickerLayer
import PremiumStatusViews
import TelegramContext
import DiceCache
import TelegramTheme
import TelegramUtils
import LocationUI
import CoreLocation
import MapKit
import Localization
import TelegramMediaUtils
import ChatUI
import ChatModeTypes
import ShortPeerRow
import EmojiReplacements
import FeatureNavigation
import InputDataUI
import InputView
import LoomCore
import LoomUI
import MediaRecorder
import MediaRecorderUI
import SelectPeersUI
import StarsUI

private final class StoryRecordingSessionAdapter: StoryRecordingSession {
    let state: ChatRecordingState

    init(_ state: ChatRecordingState) {
        self.state = state
    }

    var isAudio: Bool { state is ChatRecordingAudioState }
    var autohold: Bool { state.autohold }
    var analyticsContext: AnalyticsContext? { state.analyticsContext }
    var analyticsRecordingJourney: AnalyticsRecordingJourney? { state.analyticsRecordingJourney }
    var contextBoundData: Signal<[MediaSenderContainer], NoError> { state.contextBoundData }
    var micLevel: Signal<Float, NoError> { state.micLevel }
    var status: Signal<StoryRecordingStatus, NoError> {
        state.status |> map { value in
            switch value {
            case let .paused(duration): return .paused(duration: duration)
            case let .recording(duration): return .recording(duration: duration)
            }
        }
    }
    var holdUpdates: Signal<Bool, NoError> { state.holdpromise.get() }
    func setHold(_ value: Bool) { state.holdpromise.set(value) }
    func stop() { state.stop() }
    func dispose() { state.dispose() }
}

private final class StoryDocumentPasteCoordinatorAdapter: StoryDocumentPasteCoordinator {
    private let coordinator = ChatDocumentPasteCoordinator()

    func paste(_ signal: Signal<NSAttributedString, NoError>, chatSession: any StoryChatSession, completion: @escaping (NSAttributedString, (NSAttributedString) -> Void) -> Void) {
        guard let interaction = chatSession.underlyingObject as? ChatInteraction else { return }
        coordinator.paste(signal, interaction: interaction, completion: completion)
    }

    func dispose() {
        coordinator.dispose()
    }
}

private final class StoryCaptionSuggestionsHostImpl: StoryCaptionSuggestionsHost {
    private let interaction: ChatInteraction
    private let helper: InputContextHelper

    init(context: any AccountContextProtocol, getHeight: @escaping () -> CGFloat, onSelectPeer: @escaping (Peer) -> Void) {
        let interaction = ChatInteraction(chatLocation: .peer(context.peerId), context: context)
        interaction.movePeerToInput = onSelectPeer
        let helper = InputContextHelper(chatInteraction: interaction)
        helper.getHeight = getHeight
        self.interaction = interaction
        self.helper = helper
    }

    func updateLayoutIfVisible(animated: Bool) {
        if helper.accessoryView != nil {
            helper.updateLayout(animated: animated)
        }
    }

    func showMentions(_ peers: [Peer], in view: NSView, relativeView: NSView, animated: Bool) {
        helper.context(with: peers.isEmpty ? nil : .mentions(peers), for: view, relativeView: relativeView, animated: animated)
    }

    func dismiss(in view: NSView?, relativeView: NSView) {
        helper.viewWillRemove()
        if let view {
            helper.context(with: nil, for: view, relativeView: relativeView, animated: false)
        }
    }
}

private final class StorySendAsViewHostImpl: StorySendAsViewHost {
    private let sendAsView = ChatInputSendAsView(frame: NSMakeRect(0, 0, 40, 40))

    var view: NSView { sendAsView }

    func update(peers: [SendAsPeer], currentPeerId: PeerId, chatSession: any StoryChatSession, animated: Bool, photoSize: CGFloat) {
        guard let interaction = chatSession.underlyingObject as? ChatInteraction else { return }
        sendAsView.menuPresentation = .init(colors: darkAppearance.colors)
        sendAsView.update(peers, currentPeerId: currentPeerId, chatInteraction: interaction, animated: animated, photoSize: photoSize)
    }
}

private final class StoryReactionsListHostImpl: StoryReactionsListHost {
    private let listView: ContextAddReactionsListView

    var view: NSView { listView }

    init(_ listView: ContextAddReactionsListView) {
        self.listView = listView
    }

    func invokeFirst() {
        listView.invokeFirst()
    }
}

private final class StoryChatSessionAdapter: StoryChatSession {
    let chatInteraction: ChatInteraction
    private let inputContextHelper: InputContextHelper
    private var contextQueryState: (ChatPresentationInputQuery?, Disposable)?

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
    var onAppendAttributedText: ((NSAttributedString) -> Void)?
    var onPresentPreviewSenderWithJourney: (([URL], Bool, NSAttributedString?, AnalyticsContext?, AnalyticsMediaJourney?) -> Void)?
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

        helper.didScroll = { [weak self] in
            self?.onInputContextDidScroll?()
        }
        interaction.toggleSendAs = { [weak self] peerId in
            self?.onToggleSendAs?(peerId)
        }
        interaction.sendAppFile = { [weak self] file, _, _, _, _, _, _ in
            self?.onSendAppFile?(file, nil, nil)
        }
        interaction.sendCreatedStickerWithAnalytics = { [weak self] file, analyticsContext, request in
            self?.onSendAppFile?(file, analyticsContext, request)
        }
        interaction.sendAppFileWithContext = { [weak self] file, _, _, _, _, _, _, analyticsContext in
            self?.onSendAppFile?(file, analyticsContext, nil)
        }
        interaction.sendPlainText = { [weak self] text in
            self?.onSendPlainText?(text)
        }
        interaction.appendAttributedText = { [weak self] attr in
            self?.onAppendAttributedText?(attr)
        }
        interaction.presentPreviewSender = { [weak interaction] urls, asMedia, attributedString, analyticsContext in
            interaction?.showPreviewSender(urls, asMedia, attributedString, analyticsContext: analyticsContext, journey: nil)
        }
        interaction.presentPreviewSenderWithJourney = { [weak self] urls, asMedia, attributedString, inheritedContext, journey in
            self?.onPresentPreviewSenderWithJourney?(urls, asMedia, attributedString, inheritedContext, journey)
        }
        interaction.sendMessageWithAnalytics = { _, _, _, submission, part in
            submission?.skip(part: part)
        }
        interaction.sendMedias = { [weak interaction] medias, caption, isCollage, additionText, silent, atDate, isSpoiler, messageEffect, leadingText in
            interaction?.sendMediasObserved(medias, caption, isCollage, additionText, silent, atDate, isSpoiler, messageEffect, leadingText, submission: nil, part: 0)
        }
        interaction.sendMediasWithAnalytics = { [weak self] medias, caption, isCollage, additionText, silent, atDate, isSpoiler, messageEffect, leadingText, submission, part, spoilerIndices in
            self?.onSendMediasWithAnalytics?(medias, caption, isCollage, additionText, silent, atDate?.date, isSpoiler, messageEffect, leadingText, submission, part, spoilerIndices)
        }
        interaction.sendMedia = { [weak interaction] container in
            interaction?.sendMediaObserved(container, journey: nil)
        }
        interaction.sendMediaWithJourney = { [weak self] media, journey, analyticsContext in
            self?.onSendMediaWithJourney?(media, journey, analyticsContext)
        }
        interaction.sendRecordingMediaWithAnalytics = { [weak self] media, analyticsContext, request in
            self?.onSendRecordingMediaWithAnalytics?(media, analyticsContext, request)
        }
        interaction.attachFile = { [weak self] _ in
            self?.onAttachFile?()
        }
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

    deinit {
        contextQueryState?.1.dispose()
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
                if let (updatedContextQueryState, updatedContextQuerySignal) = contextQueryResultStateForChatInterfacePresentationState(value, context: self.chatInteraction.interactionContext, currentQuery: self.contextQueryState?.0) {
                    self.contextQueryState?.1.dispose()
                    var inScope = true
                    var inScopeResult: ((ChatPresentationInputQueryResult?) -> ChatPresentationInputQueryResult?)?
                    self.contextQueryState = (updatedContextQueryState, (updatedContextQuerySignal |> deliverOnMainQueue).start(next: { [weak self] result in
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
                    if let inScopeResult {
                        self.chatInteraction.update(animated: animated) {
                            $0.updatedInputQueryResult { previousResult in
                                return inScopeResult(previousResult)
                            }
                        }
                    }
                }
            }
            self.onInputStateChanged?(value.effectiveInput, value.isEmojiSection, value.slowMode, value.inputQueryResult != oldValue.inputQueryResult, animated)
        })
    }

    func setAlwaysPaidMessage(_ value: Bool) {
        chatInteraction.update { $0.withUpdatedAlwaysPaidMessage(value) }
    }

    func setStarsState(_ state: StarsContext.State?) {
        chatInteraction.update { $0.withUpdatedStarsState(state) }
    }

    func updateStoryPeer(_ peer: Peer?, paidMessage: StarsAmount?, alwaysPaidMessage: Bool, slowModeTimeout: Int32?, slowModeValidUntil: Int32?, timestamp: Int32) {
        chatInteraction.update { current in
            var current = current
            current = current.updatedPeer { _ in peer }
            if peer != nil {
                current = current.withUpdatedSendPaidMessageStars(paidMessage).withUpdatedAlwaysPaidMessage(alwaysPaidMessage)
            }
            if slowModeTimeout != nil {
                current = current.updateSlowMode { value in
                    var value = value ?? SlowMode()
                    value = value.withUpdatedValidUntil(slowModeValidUntil)
                    if let timeout = slowModeValidUntil {
                        if timeout > timestamp {
                            value = value.withUpdatedTimeout(timeout - timestamp)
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
    }

    func updateEffectiveInputState(_ state: ChatTextInputState) {
        chatInteraction.update { $0.withUpdatedEffectiveInputState(state) }
    }

    func setSelectionState(active: Bool) {
        if active {
            chatInteraction.update { $0.withSelectionState() }
        } else {
            chatInteraction.update { $0.withoutSelectionState() }
        }
    }

    func appendText(_ attributed: NSAttributedString) {
        chatInteraction.appendText(attributed)
    }

    func clean() {
        contextQueryState?.1.dispose()
        contextQueryState = nil
        chatInteraction.clean()
    }

    func invalidateDocumentPastes() {
        chatInteraction.invalidateDocumentPastes()
    }

    func captureDeferredSendAction() -> StoryDeferredSendAction {
        let action = chatInteraction.captureDeferredSendAction()
        return StoryDeferredSendAction(isAvailable: { action.isAvailable }, takeIfCurrent: { action.takeIfCurrent() })
    }

    func captureAnalyticsContext(inherited: AnalyticsContext?, sourcePeerId: PeerId?) -> AnalyticsContext {
        if let inherited {
            return chatInteraction.captureAnalyticsContext(inherited: inherited)
        }
        return chatInteraction.captureAnalyticsContext(sourcePeerId: sourcePeerId)
    }

    func makeMediaAnalyticsJourney(context: AnalyticsContext, entry: AnalyticsMediaJourney.Spec.EntryPoint, mode: AnalyticsMediaJourney.Spec.MediaMode) -> AnalyticsMediaJourney? {
        chatInteraction.makeMediaAnalyticsJourney(context: context, entry: entry, mode: mode, source: .storiesViewer)
    }

    func showPreviewSender(_ urls: [URL], asMedia: Bool, attributedString: NSAttributedString?, analyticsContext: AnalyticsContext?, journey: AnalyticsMediaJourney?) {
        chatInteraction.showPreviewSender(urls, asMedia, attributedString, analyticsContext: analyticsContext, journey: journey)
    }

    func sendMediaObserved(_ medias: [MediaSenderContainer], analyticsContext: AnalyticsContext?) {
        chatInteraction.sendMediaObserved(medias, journey: nil, analyticsContext: analyticsContext)
    }

    func sendRecordingMediaObserved(_ medias: [MediaSenderContainer], analyticsContext: AnalyticsContext?, request: AnalyticsRecordingRequest?) {
        chatInteraction.sendRecordingMediaObserved(medias, analyticsContext: analyticsContext ?? Analytics.shared.unresolvedContext(), request: request)
    }

    func attachFile() {
        chatInteraction.attachFile(false)
    }

    func attachPhotoOrVideo(_ type: StoryAttachMediaType?) {
        let mapped: ChatInteraction.AttachMediaType?
        switch type {
        case .photo?: mapped = .photo
        case .video?: mapped = .video
        case nil: mapped = nil
        }
        chatInteraction.attachPhotoOrVideo(mapped)
    }

    func processPasteboard(_ pasteboard: NSPasteboard, window: Window) -> Bool {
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
    let controller = context.bindings.rootNavigation().controller as? ChatController
    if controller?.chatLocation.peerId != peerId {
        context.bindings.rootNavigation().push(ChatAdditionController(context: context, chatLocation: .peer(peerId), focusTarget: .init(messageId: messageId), initialAction: initial))
    } else {
        if let target = ChatFocusTarget(messageId: messageId) {
            controller?.chatInteraction.focusMessageId(nil, target, .CenterEmpty)
        }
    }
}

private final class StoryEntertainmentHostImpl: StoryEntertainmentHost {
    let entertainment: EntertainmentViewController
    let emojiController: ViewController?
    let emojiPanel = EmojiesPanel()

    var entertainmentController: ViewController {
        return entertainment
    }

    init(context: AccountContext, size: NSSize, presentation: TelegramPresentationTheme, analyticsContext: AnalyticsContext) {
        self.entertainment = EntertainmentViewController(size: size, context: context, mode: .stories, presentation: presentation)
        self.emojiController = EmojiesController(context, panel: emojiPanel, presentation: presentation, glassSurface: true)
        self.entertainment.analyticsContext = analyticsContext
        self.emojiController?.analyticsContext = analyticsContext
    }

    func update(chatInteraction: AnyObject) {
        guard let chatInteraction = chatInteraction as? ChatInteraction else { return }
        entertainment.update(with: chatInteraction)
    }

    func updateEmojiPanel(chatInteraction: AnyObject) {
        guard let chatInteraction = chatInteraction as? ChatInteraction else { return }
        emojiPanel.update(with: entertainment.interactions, chatInteraction: chatInteraction)
    }
}

private final class StoryEmojiPopoverHostImpl: StoryEmojiPopoverHost {
    private let context: AccountContext
    private let presentation: TelegramPresentationTheme
    private let emojiPanel = EmojiesPanel()
    private var emojiController: ViewController?

    init(context: AccountContext, presentation: TelegramPresentationTheme) {
        self.context = context
        self.presentation = presentation
    }

    func show(for anchor: Control, insert: @escaping (NSAttributedString) -> Void) {
        guard let emoji = emojiController ?? EmojiesController(context, panel: emojiPanel, presentation: presentation, glassSurface: true) else { return }
        emojiController = emoji
        let interaction = EntertainmentInteractions(.emoji, peerId: context.peerId)
        interaction.sendEmoji = { text, _ in insert(.init(string: text)) }
        interaction.sendAnimatedEmoji = { sticker, _, _, _, _ in
            let file = sticker.file._parse()
            insert(.makeAnimated(file, text: (file.customEmojiText ?? file.stickerText ?? clown).fixed))
        }
        emojiPanel.update(with: interaction, chatInteraction: ChatInteraction(chatLocation: .peer(context.peerId), context: context))
        showPopover(for: anchor, with: emoji)
    }
}

func installStoriesUIHooks() {
    var hooks = StoriesHooks(
        generateLiveStreamBadge: generateLiveStreamBadge(fontSize:outerColor:),
        generateTheme: { palette, cloudTheme, bubbled, fontSize, wallpaper in
            return generateTheme(palette: palette, cloudTheme: cloudTheme, bubbled: bubbled, fontSize: fontSize, wallpaper: wallpaper)
        },
        findShareModal: { controller in
            return findModal(LoomModalController.self, isAboveTo: controller)
        },
        executeInAppLink: { link, afterComplete in
            execute(inapp: link as! inAppLink, afterComplete: afterComplete)
        }
    )
    hooks.loomEnvironment = telegramLoomEnvironment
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
    hooks.fixUndefinedEmojies = { text in
        text.fixUndefinedEmojies()
    }
    hooks.selectStoryPrivacyPeers = { window, context, title, presentation, selectedPeerIds in
        let behavior = SelectContactsBehavior(settings: [.contacts, .remote, .excludeBots], customTheme: { .initialize(presentation) })
        return selectModalPeers(window: window, context: context, title: title, behavior: behavior, selectedPeerIds: selectedPeerIds)
    }
    hooks.makeStoryEntertainment = { context, size, presentation, analyticsContext in
        guard let context = context as? AccountContext else { return nil }
        return StoryEntertainmentHostImpl(context: context, size: size, presentation: presentation, analyticsContext: analyticsContext)
    }
    hooks.makeStoryEmojiPopover = { context, presentation in
        guard let context = context as? AccountContext else { return nil }
        return StoryEmojiPopoverHostImpl(context: context, presentation: presentation)
    }
    hooks.showStoryReactionsWindow = { context, peerId, selectedItems, view, presentation, name, react, onClose in
        guard let collector = view as? (NSView & StickerFramesCollector) else { return }
        let mapped: [EmojiesSectionRowItem.SelectedItem] = selectedItems.map { item in
            switch item {
            case let .builtin(emoji):
                return .init(source: .builtin(emoji), type: .transparent)
            case let .custom(fileId):
                return .init(source: .custom(fileId), type: .transparent)
            }
        }
        let window = ReactionsWindowController(context, peerId: peerId, selectedItems: mapped, react: { sticker, fromRect in
            react(sticker.file._parse(), fromRect)
        }, onClose: onClose, presentation: presentation, name: name)
        window.show(collector)
    }
    hooks.premiumStatusControlSize = PremiumStatusControl.controlSize(_:_:left:)
    hooks.makePremiumStatusLayer = { peer, context, left, isSelected in
        guard let layer = PremiumStatusLayer.layer(peer, account: context.account, inlinePacksContext: context.inlinePacksContext, left: left, isSelected: isSelected, cached: nil, animated: false) else {
            return nil
        }
        return (layer, { [weak layer] view in
            layer?.visibilityView = view
        })
    }
    hooks.animatedEmojies = { context, emojis in
        context.diceCache.animatedEmojies(for: Set(emojis))
    }
    hooks.emojiesReactions = { context, count in
        context.diceCache.emojies_reactions(count)
    }
    hooks.fileExtensions = { group in
        switch group {
        case .photo: return photoExts
        case .video: return videoExts
        case .audio: return audioExts
        case .media: return mediaExts
        }
    }
    hooks.openFilePanel = { exts, allowMultiple, canChooseDirectories, window, appearance, analyticsContext, cancelled, completion in
        let resolvedAppearance = appearance ?? theme.appearance
        if let cancelled {
            filePanel(with: exts, allowMultiple: allowMultiple, canChooseDirectories: canChooseDirectories, for: window, appearance: resolvedAppearance, presentation: filePanelPresentation(analyticsContext), cancelled: cancelled, completion: completion)
        } else {
            filePanel(with: exts, allowMultiple: allowMultiple, canChooseDirectories: canChooseDirectories, for: window, appearance: resolvedAppearance, presentation: filePanelPresentation(analyticsContext), completion: completion)
        }
    }
    hooks.showSavedPathSuccess = { path in
        FilePanelsHooks.shared?.showSavedPathSuccess(path)
    }
    hooks.startStoryRecording = { context, analyticsContext, journey, isAudio, autohold, sendMedia, sendRecordingMedia, resetState in
        let state: ChatRecordingState
        if isAudio {
            state = ChatRecordingAudioState(context: context, liveUpload: false, autohold: autohold)
            state.inheritAnalyticsContext(analyticsContext)
            state.analyticsRecordingJourney = journey
            state.start()
        } else {
            let videoState = ChatRecordingVideoState(context: context, liveUpload: false, autohold: autohold)
            state = videoState
            state.inheritAnalyticsContext(analyticsContext)
            state.analyticsRecordingJourney = journey
            guard let controller = VideoRecorderModalController(context: context, state: videoState, sendMedia: sendMedia, sendRecordedMedia: sendRecordingMedia, resetState: resetState) else {
                return nil
            }
            showModal(with: controller, for: context.window)
        }
        return StoryRecordingSessionAdapter(state)
    }
    hooks.closeStoryVideoRecorder = {
        closeModal(VideoRecorderModalController.self)
    }
    hooks.starReactionLiveLayers = StarReactionsLoomLibrary.liveLayers
    hooks.makeStarSliderMapper = { realValue, maxRealValue, maxSliderValue, isLogarithmic, minValue in
        let initial = Star_SliderAmount(realValue: realValue, maxRealValue: maxRealValue, maxSliderValue: maxSliderValue, isLogarithmic: isLogarithmic, minValue: minValue)
        return StoryStarSliderMapper(
            initialRealValue: initial.realValue,
            initialSliderValue: initial.sliderValue,
            minValue: initial.minValue,
            sliderValueForReal: { initial.withRealValue($0).sliderValue },
            clampedSliderValue: { initial.withSliderValue($0).sliderValue },
            realValueForSlider: { initial.withSliderValue($0).realValue }
        )
    }
    hooks.makeStarAmountBadgeLayout = { registry in
        let badgeText = StarsAmountBadgeText(registry: registry)
        return { label in
            badgeText.record(label)
        }
    }
    hooks.showStarsTopupPurchase = { context, peer, value, window in
        showStarsTopup(context: context, source: .purchase(peer, value), for: window)
    }
    hooks.makeLiveStreamStarReactionsController = { context, peer, topPeers, onReact, presentation in
        Star_ReactionsController(context: context, source: .liveStream(peer, topPeers, callback: .init(value: { count, _, _ in
            onReact(count)
        })), presentation: presentation)
    }
    hooks.makeStoryChatSession = { context, origin in
        StoryChatSessionAdapter(context: context, origin: origin)
    }
    hooks.makeStoryCaptionSuggestions = { context, getHeight, onSelectPeer in
        StoryCaptionSuggestionsHostImpl(context: context, getHeight: getHeight, onSelectPeer: onSelectPeer)
    }
    hooks.makeStorySendAsView = {
        StorySendAsViewHostImpl()
    }
    hooks.makeStoryDocumentPasteCoordinator = {
        StoryDocumentPasteCoordinatorAdapter()
    }
    hooks.pasteboardAttributedText = InputPasteboardParser.attributedText
    hooks.makeStoryReactionsList = { context, available, maxCount, allowToAll, presentation, add, reveal in
        let width = ContextAddReactionsListView.width(for: available.count, maxCount: maxCount, allowToAll: allowToAll)
        let rect = NSMakeRect(0, 0, width + 20 + (allowToAll ? 0 : 20), 40 + 20)
        let panel = MenuPanelWindow(contentRect: rect, styleMask: [.fullSizeContentView], backing: .buffered, defer: false)
        let revealHandler: ((ContextAddReactionsListView & StickerFramesCollector) -> Void)? = reveal.map { reveal in
            { view in reveal(view) }
        }
        let view = ContextAddReactionsListView(frame: rect, context: context, list: available, add: { value, _, fromRect in
            add(value, fromRect)
        }, radiusLayer: nil, revealReactions: revealHandler, presentation: presentation, hasBubble: false, aboveText: nil)
        return (panel, StoryReactionsListHostImpl(view))
    }
    hooks.makeSeenPeerMenuItem = { title, peer, context, handler in
        ReactionPeerMenu(title: title, handler: handler, peer: peer, context: context, reaction: nil, destination: .common)
    }
    hooks.transformStoryCaption = { peerId, text in
        ChatAgentHooks.shared.transform?(peerId, .story, text)
    }
    hooks.swapEmojiQueryRange = { input in
        guard let state = textInputStateContextQueryRangeAndType(input, includeContext: false),
              state.1.contains(.swapEmoji) else { return nil }
        return state.0
    }
    hooks.openStoryChat = openStoryChatImpl(_:peerId:messageId:initial:)
    hooks.verifyChatSendPayment = verifyChatSendPayment(for:header:information:ok:option:analyticsContext:successHandler:cancelHandler:dismissed:)
    hooks.bindPreviewSendValidation = { controller, isCurrent in
        ChatUIHooks.shared.bindPreviewSendValidation(controller, isCurrent)
    }
    hooks.attachPreviewJourney = { controller, journey in
        ChatUIHooks.shared.attachPreviewJourney(controller, journey)
    }
    hooks.applyMessageEntities = { entities, text, context, options in
        let monospacedPre = options.monospacedPre ?? theme.colors.monospacedPre
        let monospacedCode = options.monospacedCode ?? theme.colors.monospacedCode
        return ChatMessageEntities.applyMessageEntities(with: [TextEntitiesMessageAttribute(entities: entities)], for: text, message: nil, context: context, fontSize: options.fontSize, openInfo: options.openInfo, hashtag: options.hashtag ?? { _ in }, textColor: options.textColor, linkColor: options.linkColor, monospacedPre: monospacedPre, monospacedCode: monospacedCode, underlineLinks: options.underlineLinks, isDark: true, bubbled: false)
    }
    hooks.detectStoryLinks = { attr, context in
        ChatHistoryLink.detectLinks(attr, type: [.Links], context: context)
    }
    hooks.generateMentionEntities = { text in
        generateTextEntities(text, enabledTypes: [.mention])
    }
    hooks.formatRelativeTimestamp = stringForRelativeTimestamp(relativeTimestamp:relativeTo:)
    StoriesHooks.install(hooks)
}

func makeStoryCanvasController(context: any AccountContextProtocol, image: CGImage, setup: StoryCanvasSetup, previous: (any StoryCanvasEdits)?, apply: @escaping ((any StoryCanvasEdits)?) -> Void, cancel: @escaping () -> Void) -> ViewController? {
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
        guard let picker = LocationModalController(storyContext: context, coordinate: coordinate, selection: { venue, title, country in
            completion(EditImageCanvasLocation(venue: venue, title: title, countryCode: country))
        }) else { return }
        showModal(with: picker, for: window)
    }
    let defaultLimit = EngineConfiguration.UserLimits.defaultValue.maxStoriesLinksCount
    let configuredLimit = context.appConfiguration.data?["stories_area_url_max"] as? Double
    if let configuredLimit, configuredLimit.isFinite, configuredLimit >= 0, configuredLimit <= Double(Int32.max) {
        options.maximumStoryLinks = Int(configuredLimit)
    } else {
        options.maximumStoryLinks = Int(defaultLimit)
    }
    options.pickStoryLink = { window, existing, completion in
        guard existing != nil || context.isPremium else {
            AppActions.perform(.featureShowPremiumBoarding, context, (window, nil, false, theme, nil))
            return
        }
        if let controller = StoryLinkPickerController(context: context, existing: existing, completion: completion) {
            showModal(with: controller, for: window)
        }
    }
    let reactionLimitKey = "stories_suggested_reactions_limit_" + (context.isPremium ? "premium" : "default")
    let reactionLimit = context.appConfiguration.data?[reactionLimitKey] as? Double
    if let reactionLimit, reactionLimit.isFinite, reactionLimit >= 0, reactionLimit <= Double(Int32.max) {
        options.maximumStoryReactions = Int(reactionLimit)
    } else {
        options.maximumStoryReactions = Int(EngineConfiguration.UserLimits.defaultValue.maxStoriesSuggestedReactions)
    }
    options.loadStoryHeartArtwork = {
        context.engine.stickers.availableReactions() |> take(1)
            |> mapToSignal { available -> Signal<EditImageCanvasReaction?, NoError> in
                guard let heart = available?.reactions.first(where: { $0.value == .builtin("❤") }) else { return .single(nil) }
                return storyReactionArtwork(account: context.account, reaction: heart.value, file: heart.staticIcon._parse(), useFallback: false)
            } |> deliverOnMainQueue
    }
    options.makeStoryReactionPicker = { current, completion in
        return storyReactionPicker(context: context as! AccountContext, current: current, completion: completion)
    }
    options.loadStoryWeather = { storyWeather(context: context) }
    switch setup.tool {
    case .draw: break
    case .text: options.initialTool = .text
    case .stickers: options.initialTool = .stickers
    case .link: options.initialTool = .link
    case let .preview(point): options.initialTool = .storyPreview(point)
    }
    return EditImageCanvasStoryController(image: image, actions: previous?.paintings ?? [], entities: entities,
        context: context, updatedImage: { paintings, entities in
            applied = true
            apply(paintings.isEmpty && entities.isEmpty ? nil : RetainedStoryCanvasEdits(paintings: paintings, entities: entities))
        }, closeHandler: {
            if !applied {
                cancel()
            }
        }, options: options)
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

    func archive() throws -> Data {
        return try EditImageCanvasArchive.encode(paintings: paintings, entities: entities)
    }

    func renderPhoto(_ image: CGImage) -> CGImage {
        return edits.makeImage(image, interface: false)
    }

    func videoOverlay(size: CGSize) -> ((Double) -> CGImage?)? {
        guard let base = generateImage(size, contextGenerator: { size, context in
            context.clear(CGRect(origin: .zero, size: size))
        }, scale: 1) else { return nil }
        if let animated = edits.videoOverlay(base: base) {
            return animated
        }
        let overlay = renderPhoto(base)
        return { _ in overlay }
    }

    func animatedPhotoFrames(_ image: CGImage) -> ((Double) -> CGImage?)? {
        return edits.videoOverlay(base: image)
    }

    func renderAnimatedPhoto(_ image: CGImage) -> Signal<URL?, NoError> {
        return edits.renderAnimatedPhoto(image)
    }
}

private func storyReactionArtwork(account: Account, reaction: MessageReaction.Reaction, file: TelegramMediaFile,
                                  useFallback: Bool = true) -> Signal<EditImageCanvasReaction?, NoError> {
    return imageCanvasStickerPreview(account: account, file: file, size: CGSize(width: 384, height: 384))
        |> timeout(5, queue: .mainQueue(), alternate: .single(nil))
        |> map { image in
            var resolved = image
            if resolved == nil, useFallback, case let .builtin(value) = reaction {
                resolved = editImageCanvasEmojiImage(value)
            }
            return resolved.map { EditImageCanvasReaction(reaction: reaction, image: $0, isTemplate: file.isCustomTemplateEmoji) }
        }
}

private func storyReactionPicker(context: AccountContext, current: MessageReaction.Reaction,
                                 completion: @escaping (EditImageCanvasReaction) -> Void) -> ViewController? {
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
                } else {
                    return .single(nil)
                }
                return storyReactionArtwork(account: context.account, reaction: reaction, file: builtin?.staticIcon._parse() ?? file)
            } |> deliverOnMainQueue
        request.set(result.start(next: { [weak picker] selected in
            guard let picker, picker.popover?.isShown == true else { return }
            if let selected {
                picker.closePopover()
                completion(selected)
            } else if let window = picker.window {
                showModalText(for: window, text: L.storiesHooksInstall.reactionLoadFailed)
            }
        }))
    }
    panel.update(with: interactions, chatInteraction: ChatInteraction(chatLocation: .peer(context.peerId), context: context))
    return picker
}

private func storyWeather(context: any AccountContextProtocol) -> Signal<EditImageCanvasWeatherResult, NoError> {
    let username = (context.appConfiguration.data?["weather_search_username"] as? String ?? "izweatherbot")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    guard !username.isEmpty else { return .single(.unavailable) }
    let location: Signal<CLLocation?, NoError> = requestUserLocation()
        |> map { result -> CLLocation? in
            if case let .success(location) = result { return location }
            return nil
        }
        |> `catch` { _ in .single(nil) }
        |> timeout(15, queue: .mainQueue(), alternate: .single(nil))
    return location |> mapToSignal { location -> Signal<EditImageCanvasWeatherResult, NoError> in
        guard let location else { return .single(.locationUnavailable) }
        let coordinate = location.coordinate
        let weather = context.engine.peers.resolvePeerByName(name: username, referrer: nil)
            |> filter {
                if case .result = $0 { return true }
                return false
            }
            |> take(1)
            |> mapToSignal { result -> Signal<ChatContextResultCollection?, NoError> in
                guard case let .result(peer?) = result else { return .single(nil) }
                return context.engine.messages.requestChatContextResults(botId: peer.id, peerId: context.peerId, query: "",
                    location: .single((coordinate.latitude, coordinate.longitude)), offset: "")
                    |> map { $0?.results }
                    |> `catch` { _ in .single(nil) }
            }
            |> timeout(8, queue: .mainQueue(), alternate: .single(nil))
        return weather |> mapToSignal { collection -> Signal<EditImageCanvasWeatherResult, NoError> in
            guard let result = collection?.results.first, let emoji = result.title,
                  let temperature = result.description.flatMap(Double.init),
                  let reading = EditImageCanvasWeather(emoji: emoji, temperature: temperature) else { return .single(.unavailable) }
            return storyWeatherArtwork(context: context, reading: reading)
        }
    } |> deliverOnMainQueue
}

private func storyWeatherArtwork(context: any AccountContextProtocol, reading: EditImageCanvasWeather) -> Signal<EditImageCanvasWeatherResult, NoError> {
    let animated = context.diceCache.animatedEmojies(for: [reading.emoji])
        |> take(1)
        |> map { items -> TelegramMediaFile? in
            let emoji = reading.emoji
            let stripped = emoji.replacingOccurrences(of: "\u{fe0f}", with: "")
            return (items[emoji] ?? items[stripped] ?? items[stripped + "\u{fe0f}"])?.file._parse()
        }
        |> timeout(2, queue: .mainQueue(), alternate: .single(nil))
    return animated |> mapToSignal { file -> Signal<EditImageCanvasWeatherResult, NoError> in
        guard let file else { return .single(.weather(reading)) }
        let preview = imageCanvasStickerPreview(account: context.account, file: file, size: CGSize(width: 256, height: 256))
        let animation: Signal<EditImageCanvasStickerAnimation?, NoError>
        if file.isAnimatedSticker || file.isVideoSticker {
            animation = context.account.postbox.mediaBox.resourceData(file.resource) |> filter { $0.complete } |> take(1)
                |> map { EditImageCanvasStickerAnimation(kind: file.isVideoSticker ? .webm : .lottie, path: $0.storagePath) }
        } else {
            animation = .single(nil)
        }
        return combineLatest(preview, animation)
            |> take(1)
            |> map { image, animation -> EditImageCanvasWeatherResult in
                let result = EditImageCanvasWeather(emoji: reading.emoji, temperature: reading.temperature, image: image, animation: animation)
                return .weather(result ?? reading)
            }
            |> timeout(3, queue: .mainQueue(), alternate: .single(.weather(reading)))
    }
}
