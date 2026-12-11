import Cocoa
import AppAnalytics
import ArchiveUtils
import ChatHistoryModel
import FoundationUtils
import InAppSettings
import InputDataUI
import InputView
import ShortPeerRow
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import PreviewSenderUI
import ImageCanvasUI
import EntertainmentUI
import ChatUI
import AlertsUI
import Localization
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramMediaUtils

private final class ImageCanvasEntertainment {
    private static var cached: ImageCanvasEntertainment?

    let entertainment: EntertainmentViewController
    let chatInteraction: ChatInteraction
    private weak var context: AccountContext?
    private let accountsDisposable = MetaDisposable()

    private init(context: AccountContext) {
        self.context = context
        self.chatInteraction = ChatInteraction(chatLocation: .peer(PeerId(0)), context: context)
        self.entertainment = EntertainmentViewController(size: NSMakeSize(350, 350), context: context, mode: .common)
        self.entertainment.update(with: chatInteraction)
    }

    deinit {
        accountsDisposable.dispose()
    }

    static func get(_ context: AccountContext) -> ImageCanvasEntertainment {
        if let cached = cached, cached.context === context {
            return cached
        }
        let value = ImageCanvasEntertainment(context: context)
        cached = value
        let accountId = context.account.id
        value.accountsDisposable.set((context.sharedContext.activeAccounts |> deliverOnMainQueue).start(next: { [weak value] accounts in
            if accounts.primary?.id != accountId, let value, cached === value {
                cached = nil
            }
        }))
        return value
    }
}

final class ImageCanvasStickerPickerImpl: EditImageCanvasStickerPicker {
    private let context: AccountContext
    private let entertainment: EntertainmentViewController
    private let disposable = MetaDisposable()
    private let dragDisposable = MetaDisposable()
    private let visibilityDisposable = MetaDisposable()
    var visibilityChanged: ((Bool) -> Void)?

    init(context: AccountContext) {
        self.context = context
        self.entertainment = ImageCanvasEntertainment.get(context).entertainment
        visibilityDisposable.set((entertainment.viewOnStage |> deliverOnMainQueue).start(next: { [weak self] isShown in
            self?.visibilityChanged?(isShown)
        }))
    }

    deinit {
        disposable.dispose()
        dragDisposable.dispose()
        visibilityDisposable.dispose()
        let interactions = entertainment.interactions
        interactions?.sendSticker = { _, _, _, _ in }
        interactions?.sendAnimatedEmoji = { _, _, _, _, _ in }
        interactions?.sendEmoji = { _, _ in }
        interactions?.sendGIF = { _, _, _ in }
        interactions?.dragItem = nil
    }

    func show(for control: Control, select: @escaping (EditImageCanvasStickerPick) -> Void, drag: @escaping (EditImageCanvasStickerDrag) -> Void) {
        let interactions = entertainment.interactions
        interactions?.sendSticker = { [weak self] file, _, _, _ in
            self?.pick(.file(file), disposable: self?.disposable, select: select)
            self?.entertainment.closePopover()
        }
        interactions?.sendAnimatedEmoji = { [weak self] item, _, _, _, _ in
            self?.pick(.file(item.file._parse()), disposable: self?.disposable, select: select)
            self?.entertainment.closePopover()
        }
        interactions?.sendEmoji = { [weak self] emoji, _ in
            self?.pick(.emoji(emoji), disposable: self?.disposable, select: select)
            self?.entertainment.closePopover()
        }
        interactions?.sendGIF = { [weak self] file, _, _ in
            self?.pick(.file(file), disposable: self?.disposable, select: select)
            self?.entertainment.closePopover()
        }
        var dragImage: CGImage?
        var isDragging = false
        interactions?.dragItem = { [weak self] item, image, phase in
            guard let self else {
                return
            }
            switch phase {
            case let .moved(point):
                if let image = image {
                    dragImage = image
                }
                if !isDragging {
                    isDragging = true
                    drag(.moved(dragImage, point))
                    self.pick(item, disposable: self.dragDisposable, select: { pick in
                        if isDragging {
                            dragImage = pick.image
                            drag(.preview(pick))
                        }
                    })
                } else {
                    drag(.moved(dragImage, point))
                }
            case let .ended(point):
                isDragging = false
                dragImage = nil
                self.dragDisposable.set(nil)
                drag(.ended)
                self.pick(item, disposable: self.disposable, select: { pick in
                    drag(.dropped(pick, point))
                })
            }
        }
        let inset = NSMakePoint(floor((control.bounds.width - entertainment.frame.width) / 2) - 7, 0)
        showPopover(for: control, with: entertainment, inset: inset, static: true)
    }

    func close() {
        entertainment.closePopover()
    }

    private func pick(_ item: EntertainmentDragItem, disposable: MetaDisposable?, select: @escaping (EditImageCanvasStickerPick) -> Void) {
        switch item {
        case let .emoji(emoji):
            if let image = editImageCanvasEmojiImage(emoji) {
                select(EditImageCanvasStickerPick(image: image, fileId: nil))
            }
        case let .file(file):
            if file.isAnimated && file.isVideo && !file.isVideoSticker {
                renderGif(file, disposable: disposable, select: select)
            } else {
                render(file, disposable: disposable, select: select)
            }
        }
    }

    private func renderGif(_ file: TelegramMediaFile, disposable: MetaDisposable?, select: @escaping (EditImageCanvasStickerPick) -> Void) {
        let fileId = file.fileId.id
        let fetch = freeMediaFileInteractiveFetched(context: context, fileReference: .standalone(media: file)).start()
        let signal = context.account.postbox.mediaBox.resourceData(file.resource) |> filter { $0.complete } |> take(1) |> deliverOn(resourcesQueue) |> map { data -> EditImageCanvasStickerPick? in
            guard let image = editImageCanvasVideoPreview(path: data.storagePath) else {
                return nil
            }
            return EditImageCanvasStickerPick(image: image, fileId: fileId, animation: EditImageCanvasStickerAnimation(kind: .video, path: data.storagePath))
        }
        let disposableSet = DisposableSet()
        disposableSet.add(fetch)
        disposableSet.add((signal |> deliverOnMainQueue).start(next: { pick in
            if let pick = pick {
                select(pick)
            }
        }))
        disposable?.set(disposableSet)
    }

    private func render(_ file: TelegramMediaFile, disposable: MetaDisposable?, select: @escaping (EditImageCanvasStickerPick) -> Void) {
        let fileId = file.fileId.id
        let isVideo = file.fileName == "webm-preview" || file.isVideoSticker
        let animationKind: EditImageCanvasStickerAnimation.Kind? = file.mimeType == "image/webp" ? nil : (isVideo ? .webm : .lottie)
        let image = imageCanvasStickerPreview(account: context.account, file: file)
        let animation: Signal<EditImageCanvasStickerAnimation?, NoError>
        if let animationKind = animationKind {
            animation = context.account.postbox.mediaBox.resourceData(file.resource) |> filter { $0.complete } |> take(1) |> map { data in
                return EditImageCanvasStickerAnimation(kind: animationKind, path: data.storagePath)
            }
        } else {
            animation = .single(nil)
        }
        disposable?.set((combineLatest(image, animation) |> take(1) |> deliverOnMainQueue).start(next: { image, animation in
            if let image = image {
                select(EditImageCanvasStickerPick(image: image, fileId: fileId, animation: animation))
            }
        }))
    }
}

func imageCanvasStickerPreview(account: Account, file: TelegramMediaFile,
                               size: CGSize = CGSize(width: 1024, height: 1024)) -> Signal<CGImage?, NoError> {
    let aspectSize = file.dimensions?.size.aspectFitted(size) ?? size
    let reference = FileMediaReference.standalone(media: file)
    let signal: Signal<ImageDataTransformation, NoError>
    if file.mimeType == "image/webp" {
        signal = chatMessageSticker(postbox: account.postbox, file: reference, small: false, scale: 1.0, fetched: true, onlyFullSize: true)
    } else {
        let isVideo = file.fileName == "webm-preview" || file.isVideoSticker
        signal = chatMessageAnimatedSticker(postbox: account.postbox, file: reference, small: false, scale: 1.0, size: aspectSize,
            fetched: true, onlyFullSize: true, thumbAtFrame: 0, isVideo: isVideo)
    }
    let arguments = TransformImageArguments(corners: ImageCorners(), imageSize: aspectSize, boundingSize: aspectSize,
        intrinsicInsets: NSEdgeInsets(), scale: 1.0)
    return signal |> filter { $0.data.fullSizeComplete } |> map { data -> CGImage? in
        return data.execute(arguments, data.data)?.generateImage()
    } |> filter { $0 != nil } |> take(1)
}

private final class PreviewSenderAgentGlowAdapter: PreviewSenderAgentGlowHost {
    private let glow: ChatAgentGlow

    init(host: CALayer, rect: CGRect, cornerRadius: CGFloat) {
        self.glow = ChatAgentGlow(host: host, rect: rect, cornerRadius: cornerRadius)
    }

    func show() {
        glow.show()
    }

    func finish() {
        glow.finish()
    }
}

private final class PreviewSenderDocumentPasteCoordinatorAdapter: PreviewSenderDocumentPasteCoordinator {
    private let coordinator = ChatDocumentPasteCoordinator()

    func paste(_ signal: Signal<NSAttributedString, NoError>, chatSession: any PreviewSenderChatSession, completion: @escaping (NSAttributedString, (NSAttributedString) -> Void) -> Void) {
        guard let interaction = chatSession.contextUnderlyingObject as? ChatInteraction else { return }
        coordinator.paste(signal, interaction: interaction, completion: completion)
    }

    func dispose() {
        coordinator.dispose()
    }
}

private final class PreviewSenderMediaParametersAdapter: PreviewSenderMediaParametersHost {
    let parameters: ChatMediaLayoutParameters
    private let chatInteraction: ChatInteraction?

    init(parameters: ChatMediaLayoutParameters, chatInteraction: ChatInteraction? = nil) {
        self.parameters = parameters
        self.chatInteraction = chatInteraction
    }

    func makeLabelsForWidth(_ width: CGFloat) {
        parameters.makeLabelsForWidth(width)
    }
}

private final class PreviewSenderMediaContentViewAdapter: PreviewSenderMediaContentViewHost {
    let contentView: ChatMediaContentView
    let contentIdentifier: String

    var view: NSView { contentView }

    init(contentView: ChatMediaContentView, contentIdentifier: String) {
        self.contentView = contentView
        self.contentIdentifier = contentIdentifier
    }

    func update(with media: Media, size: NSSize, context: any AccountContextProtocol, parameters: (any PreviewSenderMediaParametersHost)?, animated: Bool, positionFlags: LayoutPositionFlags?) {
        let params = (parameters as? PreviewSenderMediaParametersAdapter)?.parameters
        contentView.update(with: media, size: size, context: context, parent: nil, parameters: params, animated: animated, positionFlags: positionFlags)
    }

    func previewMediaIfPossible() -> Bool {
        contentView.previewMediaIfPossible()
    }

    func interactionContentView(for innerId: AnyHashable, animateIn: Bool) -> NSView {
        contentView.interactionContentView(for: innerId, animateIn: animateIn)
    }

    func willRemove() {
        contentView.willRemove()
    }

    func shake() {
        contentView.shake()
    }

    func quickPreviewMedia(includeExtendedTypes: Bool) -> (QuickPreviewMedia, NSView?)? {
        if contentView is VideoStickerContentView {
            if let file = contentView.media as? TelegramMediaFile {
                let reference = contentView.parent != nil ? FileMediaReference.message(message: MessageReference(contentView.parent!), media: file) : FileMediaReference.standalone(media: file)
                return (.file(reference, GifPreviewModalView.self), contentView)
            }
        } else if contentView is ChatInteractiveContentView {
            if let image = contentView.media as? TelegramMediaImage {
                let reference = contentView.parent != nil ? ImageMediaReference.message(message: MessageReference(contentView.parent!), media: image) : ImageMediaReference.standalone(media: image)
                return (.image(reference, ImagePreviewModalView.self), contentView)
            }
        } else if includeExtendedTypes, contentView is MediaAnimatedStickerView {
            if let file = contentView.media as? TelegramMediaFile {
                let reference = contentView.parent != nil ? FileMediaReference.message(message: MessageReference(contentView.parent!), media: file) : FileMediaReference.standalone(media: file)
                return (.file(reference, AnimatedStickerPreviewModalView.self), contentView)
            }
        } else if includeExtendedTypes, contentView is ChatFileContentView {
            if let file = contentView.media as? TelegramMediaFile, file.isGraphicFile, let mediaId = file.id, let dimension = file.dimensions {
                var representations: [TelegramMediaImageRepresentation] = []
                representations.append(contentsOf: file.previewRepresentations)
                representations.append(TelegramMediaImageRepresentation(dimensions: dimension, resource: file.resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
                let image = TelegramMediaImage(imageId: mediaId, representations: representations, immediateThumbnailData: file.immediateThumbnailData, reference: nil, partialReference: file.partialReference, flags: [])
                let reference = contentView.parent != nil ? ImageMediaReference.message(message: MessageReference(contentView.parent!), media: image) : ImageMediaReference.standalone(media: image)
                return (.image(reference, ImagePreviewModalView.self), contentView)
            }
        }
        return nil
    }

    func setBackgroundColor(_ color: NSColor) {
        contentView.backgroundColor = color
    }

    func setNeedsDisplay(_ value: Bool) {
        contentView.needsDisplay = value
    }
}

private final class PreviewSenderGroupedLayoutAdapter: PreviewSenderGroupedLayoutHost {
    let layout: GroupedLayout

    init(_ messages: [Message]) {
        self.layout = GroupedLayout(messages)
    }

    var count: Int { layout.count }
    var messages: [Message] { layout.messages }
    var dimensions: NSSize { layout.dimensions }

    func measure(_ size: NSSize, preview: Bool) {
        layout.measure(size, preview: preview)
    }

    func frame(at index: Int) -> NSRect {
        layout.frame(at: index)
    }

    func moveItemIfNeeded(at index: Int, point: NSPoint) -> Int? {
        layout.moveItemIfNeeded(at: index, point: point)
    }
}

private final class PreviewSenderChatSessionAdapter: PreviewSenderChatSession {
    let chatInteraction: ChatInteraction
    let contextChatInteraction: ChatInteraction
    let inputContextHelper: InputContextHelper
    private var contextQueryState: (ChatPresentationInputQuery?, Disposable)?
    private var lastQueryResult: ChatPresentationInputQueryResult?

    init(_ chatInteraction: ChatInteraction) {
        self.chatInteraction = chatInteraction
        let contextInteraction = ChatInteraction(chatLocation: chatInteraction.chatLocation, context: chatInteraction.interactionContext)
        self.contextChatInteraction = contextInteraction
        self.inputContextHelper = InputContextHelper(chatInteraction: contextInteraction)
    }

    deinit {
        contextQueryState?.1.dispose()
    }

    var context: any AccountContextProtocol { chatInteraction.interactionContext }
    var contextUnderlyingObject: AnyObject { contextChatInteraction }
    var peer: Peer? { chatInteraction.peer }
    var peerId: PeerId { chatInteraction.peerId }
    var isSecretChat: Bool { chatInteraction.presentation.peer?.isSecretChat == true }
    var isThreadMode: Bool { chatInteraction.mode.isThreadMode }
    var isHistoryOrThreadMode: Bool {
        switch chatInteraction.mode {
        case .history, .thread: return true
        default: return false
        }
    }
    var hasCustomChatContents: Bool { chatInteraction.mode.customChatContents != nil }
    var canScheduleInMenu: Bool {
        switch chatInteraction.mode {
        case .history, .thread:
            return chatInteraction.peer?.isSecretChat != true
        default:
            return false
        }
    }
    var sendMode: PreviewSenderSendMode {
        switch chatInteraction.mode {
        case .scheduled: return .scheduled
        case .history, .thread, .customChatContents: return .normal
        case .pinned, .customLink, .preview: return .disabled
        }
    }
    var cachedData: CachedPeerData? { chatInteraction.presentation.cachedData }
    var threadInfo: MessageHistoryThreadData? { chatInteraction.presentation.threadInfo }
    var slowMode: SlowMode? { chatInteraction.presentation.slowMode }
    var sendPaidMessageStars: StarsAmount? { chatInteraction.presentation.sendPaidMessageStars }
    var starsState: StarsContext.State? { chatInteraction.presentation.starsState }
    var alwaysPaidMessage: Bool { chatInteraction.presentation.alwaysPaidMessage }
    var totalBoostNeed: Int32? { chatInteraction.presentation.totalBoostNeed }
    var canScheduleWhenOnline: Bool { chatInteraction.presentation.canScheduleWhenOnline }
    var isNormalState: Bool { chatInteraction.presentation.state == .normal }
    var inputState: ChatTextInputState { chatInteraction.presentation.interfaceState.inputState }
    var effectiveInput: ChatTextInputState { chatInteraction.presentation.effectiveInput }
    var chatMessageEffect: ChatInterfaceMessageEffect? { chatInteraction.presentation.interfaceState.messageEffect }
    var contextMessageEffect: ChatInterfaceMessageEffect? { contextChatInteraction.presentation.interfaceState.messageEffect }
    var contextMessageEffectValue: AvailableMessageEffects.MessageEffect? { contextChatInteraction.presentation.messageEffect }
    var contextEffectiveInput: ChatTextInputState { contextChatInteraction.presentation.effectiveInput }
    var hasContextQueryResult: Bool { lastQueryResult != nil }

    func setInheritedAnalyticsContext(_ analyticsContext: AnalyticsContext) {
        contextChatInteraction.inheritedAnalyticsContext = analyticsContext
    }

    func captureAnalyticsContext(inherited: AnalyticsContext?) -> AnalyticsContext {
        chatInteraction.captureAnalyticsContext(inherited: inherited ?? chatInteraction.captureAnalyticsContext())
    }

    func captureDeferredSendAction() -> PreviewSenderDeferredSendAction {
        let action = chatInteraction.captureDeferredSendAction()
        return PreviewSenderDeferredSendAction(isAvailable: { action.isAvailable }, takeIfCurrent: { action.takeIfCurrent() })
    }

    func clearChatInputAndEffect() {
        chatInteraction.update {
            $0.updatedInterfaceState {
                $0.withUpdatedInputState(ChatTextInputState()).withUpdatedMessageEffect(nil)
            }
        }
    }

    func restoreChatInputAndEffect(_ input: ChatTextInputState?) {
        let effect = contextChatInteraction.presentation.interfaceState.messageEffect
        chatInteraction.update {
            $0.updatedInterfaceState { state in
                var state = state
                if let input {
                    state = state.withUpdatedInputState(input)
                }
                state = state.withUpdatedMessageEffect(effect)
                return state
            }
        }
    }

    func setChatEffectiveInput(_ input: ChatTextInputState) {
        chatInteraction.update { $0.withUpdatedEffectiveInputState(input) }
    }

    func setAlwaysPaidMessage(_ value: Bool) {
        chatInteraction.update { $0.withUpdatedAlwaysPaidMessage(value) }
    }

    func setContextMessageEffect(_ effect: ChatInterfaceMessageEffect?) {
        contextChatInteraction.update {
            $0.updatedInterfaceState {
                $0.withUpdatedMessageEffect(effect)
            }
        }
    }

    func removeContextMessageEffectRect() {
        contextChatInteraction.update {
            $0.updatedInterfaceState {
                $0.withRemovedEffectRect()
            }
        }
    }

    func setContextEffectiveInput(_ input: ChatTextInputState) {
        contextChatInteraction.update { $0.withUpdatedEffectiveInputState(input) }
    }

    func appendContextAttributedText(_ text: NSAttributedString) {
        _ = contextChatInteraction.appendText(text)
    }

    func replaceContextMention(peer: Peer, in textInputState: ChatTextInputState) {
        contextChatInteraction.update { $0.withUpdatedEffectiveInputState(textInputState) }
        if let (range, _, _) = textInputStateContextQueryRangeAndType(textInputState, includeContext: false) {
            let inputText = textInputState.inputText
            let name = peer.addressName ?? peer.compactDisplayTitle
            let distance = inputText.utf16.distance(from: range.lowerBound, to: range.upperBound)
            let replacementText = name + " "
            let atLength = peer.addressName != nil ? 0 : 1
            let appended = contextChatInteraction.appendText(replacementText, selectedRange: textInputState.selectionRange.lowerBound - distance - atLength ..< textInputState.selectionRange.upperBound)
            if peer.addressName == nil {
                let state = contextChatInteraction.presentation.effectiveInput
                var attributes = state.attributes
                attributes.append(.uid(appended.lowerBound ..< appended.upperBound - 1, peer.id.id._internalGetInt64Value()))
                let updatedState = ChatTextInputState(inputText: state.inputText, selectionRange: state.selectionRange, attributes: attributes)
                contextChatInteraction.update { $0.withUpdatedEffectiveInputState(updatedState) }
            }
        }
    }

    func setContextMovePeerToInput(_ handler: @escaping (Peer) -> Void) {
        contextChatInteraction.movePeerToInput = handler
    }

    func observeContextUpdates(_ handler: @escaping (ChatTextInputState, ChatTextInputState, Bool, Bool) -> Void) -> Disposable {
        var previousContext = contextChatInteraction.presentation
        let contextUpdates = contextChatInteraction.presentationUpdates |> distinctUntilChanged(isEqual: {
            $0.value.effectiveInput == $1.value.effectiveInput && $0.value.interfaceState.messageEffect == $1.value.interfaceState.messageEffect
        }) |> deliverOnMainQueue
        return contextUpdates.start(next: { update in
            let previous = previousContext
            previousContext = update.value
            handler(update.value.effectiveInput, previous.effectiveInput, update.value.interfaceState.messageEffect != previous.interfaceState.messageEffect, update.animated)
        })
    }

    func observeChatRestrictions(_ handler: @escaping (Bool, Bool, Bool) -> Void) -> Disposable {
        var previousChat = chatInteraction.presentation
        let chatUpdates = chatInteraction.presentationUpdates |> distinctUntilChanged(isEqual: {
            $0.value.slowMode == $1.value.slowMode && $0.value.sendPaidMessageStars == $1.value.sendPaidMessageStars
                && $0.value.effectiveInput == $1.value.effectiveInput
        }) |> deliverOnMainQueue
        return chatUpdates.start(next: { update in
            let previous = previousChat
            previousChat = update.value
            handler(update.value.slowMode != previous.slowMode, update.value.sendPaidMessageStars != previous.sendPaidMessageStars, update.value.effectiveInput != previous.effectiveInput)
        })
    }

    private func applyQueryResult(_ result: ChatPresentationInputQueryResult?, animated: Bool, hostView: @escaping () -> NSView?, anchorView: @escaping (NSView) -> NSView) {
        guard result != lastQueryResult else { return }
        lastQueryResult = result
        guard let view = hostView() else { return }
        let anchor = anchorView(view)
        inputContextHelper.context(with: result, for: view, relativeView: anchor, animated: animated)
    }

    func updateContextQuery(state: ChatTextInputState, hostView: @escaping () -> NSView?, anchorView: @escaping (NSView) -> NSView) {
        if let peer = chatInteraction.peer, let (possibleQueryRange, possibleTypes, _) = textInputStateContextQueryRangeAndType(state, includeContext: false) {
            if (possibleTypes.contains(.mention) && (peer.isGroup || peer.isSupergroup)) || possibleTypes.contains(.emoji) || possibleTypes.contains(.emojiFast) {
                let query = String(state.inputText[possibleQueryRange])
                if let (updatedContextQueryState, updatedContextQuerySignal) = chatContextQueryForSearchMention(chatLocations: [chatInteraction.chatLocation], possibleTypes.contains(.emoji) ? .emoji(query, firstWord: false) : possibleTypes.contains(.emojiFast) ? .emoji(query, firstWord: true) : .mention(query: query, includeRecent: false), currentQuery: contextQueryState?.0, context: context, filter: .filterSelf(includeNameless: true, includeInlineBots: false)) {
                    contextQueryState?.1.dispose()
                    var inScope = true
                    var inScopeResult: ((ChatPresentationInputQueryResult?) -> ChatPresentationInputQueryResult?)?
                    contextQueryState = (updatedContextQueryState, (updatedContextQuerySignal |> deliverOnMainQueue).start(next: { [weak self] result in
                        guard let self else { return }
                        if Thread.isMainThread && inScope {
                            inScope = false
                            inScopeResult = result
                        } else {
                            self.applyQueryResult(result(self.lastQueryResult), animated: true, hostView: hostView, anchorView: anchorView)
                        }
                    }))
                    inScope = false
                    if let inScopeResult {
                        applyQueryResult(inScopeResult(lastQueryResult), animated: true, hostView: hostView, anchorView: anchorView)
                    }
                }
            } else {
                contextQueryState?.1.dispose()
                applyQueryResult(nil, animated: true, hostView: hostView, anchorView: anchorView)
            }
        } else {
            contextQueryState?.1.dispose()
            applyQueryResult(nil, animated: true, hostView: hostView, anchorView: anchorView)
        }
    }

    func disposeContextQuery() {
        contextQueryState?.1.dispose()
        contextQueryState = nil
    }

    func launchMediaSendFlight(view: NSView, rect: NSRect) {
        if let source = ChatMediaSendFlightSource(view: view, rect: rect, sourceLayer: view.layer) {
            chatInteraction.mediaSendFlight?.launch(source)
        }
    }

    func sendAppFile(_ file: TelegramMediaFile, silent: Bool, caption: ChatTextInputState?, atDate: PreviewSenderSchedule?) {
        let schedule = atDate.map { ChatInteraction.Schedule(date: $0.date, repeatPeriod: $0.repeatPeriod) }
        chatInteraction.sendAppFile(file, silent, nil, false, nil, caption, schedule)
    }

    func sendMessageObserved(silent: Bool, atDate: PreviewSenderSchedule?, effect: AvailableMessageEffects.MessageEffect?, submission: AnalyticsMediaSubmission?, part: Int) {
        let schedule = atDate.map { ChatInteraction.Schedule(date: $0.date, repeatPeriod: $0.repeatPeriod) }
        chatInteraction.sendMessageObserved(silent, schedule, effect, submission: submission, part: part)
    }

    func sendMediasObserved(_ medias: [Media], input: ChatTextInputState, isCollage: Bool, additionalMessage: ChatTextInputState?, silent: Bool, atDate: PreviewSenderSchedule?, isSpoiler: Bool, spoilerIndices: Set<Int>, effect: AvailableMessageEffects.MessageEffect?, leadingText: Bool, submission: AnalyticsMediaSubmission?, part: Int) {
        let schedule = atDate.map { ChatInteraction.Schedule(date: $0.date, repeatPeriod: $0.repeatPeriod) }
        chatInteraction.sendMediasObserved(medias, input, isCollage, additionalMessage, silent, schedule, isSpoiler, effect, leadingText, submission: submission, part: part, spoilerIndices: spoilerIndices)
    }

    func isPaidMessagePriceCurrent(_ price: StarsAmount) -> Bool {
        chatPaidMessagePriceIsCurrent(chatInteraction, price)
    }

    func boostToUnrestrict(totalBoostNeed: Int32) {
        chatInteraction.boostToUnrestrict(.unblockText(totalBoostNeed))
    }
}

func installPreviewSenderChatHooks() {
    var hooks = PreviewSenderChatHooks()
    hooks.makeChatSession = { interaction in
        guard let interaction = interaction as? ChatInteraction else { return nil }
        return PreviewSenderChatSessionAdapter(interaction)
    }
    hooks.makeMediaContentView = { media in
        let node = ChatLayoutUtils.contentNode(for: media)
        return PreviewSenderMediaContentViewAdapter(contentView: node.init(frame: .zero), contentIdentifier: "\(node)")
    }
    hooks.makeInteractiveContentView = {
        let view = ChatInteractiveContentView(frame: .zero)
        view.userInteractionEnabled = false
        return PreviewSenderMediaContentViewAdapter(contentView: view, contentIdentifier: "\(ChatInteractiveContentView.self)")
    }
    hooks.mediaContentIdentifier = { media in
        "\(ChatLayoutUtils.contentNode(for: media))"
    }
    hooks.mediaContentSize = { media, width in
        ChatLayoutUtils.contentSize(for: media, with: width)
    }
    hooks.makeMediaParameters = { media, context, presentation, isSpoiler, payAmount in
        let interaction = ChatInteraction(chatLocation: .peer(PeerId(0)), context: context)
        let parameters: ChatMediaLayoutParameters
        if let file = media as? TelegramMediaFile {
            parameters = ChatMediaLayoutParameters.layout(for: file, isWebpage: false, chatInteraction: interaction, presentation: .make(theme: presentation), automaticDownload: true, isIncoming: false, autoplayMedia: AutoplayMediaPreferences.defaultSettings)
        } else {
            parameters = ChatMediaLayoutParameters(presentation: .make(theme: presentation), media: media)
        }
        parameters.forceSpoiler = isSpoiler || payAmount != nil
        parameters.payAmount = payAmount
        return PreviewSenderMediaParametersAdapter(parameters: parameters, chatInteraction: interaction)
    }
    hooks.makeGroupMediaParameters = { media, forceSpoiler in
        let parameters = ChatMediaLayoutParameters(presentation: .empty, media: media)
        parameters.forceSpoiler = forceSpoiler
        return PreviewSenderMediaParametersAdapter(parameters: parameters)
    }
    hooks.makeGroupedLayout = { messages in
        PreviewSenderGroupedLayoutAdapter(messages)
    }
    hooks.isMediaContentView = { view in
        view is ChatMediaContentView
    }
    hooks.makeMessageEffectView = { account, file, size in
        let view = InputMessageEffectView(account: account, file: file, size: size)
        view.userInteractionEnabled = false
        return view
    }
    hooks.makeMessageEffectsPanel = { context, peerId, reactions, selectedItems, current, resolvedTheme, aboveText, openPremium, updateEffect in
        let width = ContextAddReactionsListView.width(for: reactions.count, maxCount: 7, allowToAll: true)
        let w_width = width + 20
        let color = resolvedTheme.colors.darkGrayText.withAlphaComponent(0.8)
        let link = resolvedTheme.colors.link.withAlphaComponent(0.8)
        let attributed = parseMarkdownIntoAttributedString(aboveText, attributes: .init(body: .init(font: .normal(.text), textColor: color), bold: .init(font: .medium(.text), textColor: color), link: .init(font: .normal(.text), textColor: link), linkAttribute: { _ in
            (NSAttributedString.Key.link.rawValue, LinkHooks.shared.callbackLink("", { _ in
                openPremium()
            }))
        })).detectBold(with: .medium(.text))
        let aboveLayout = TextViewLayout(attributed, maximumNumberOfLines: 2, alignment: .center)
        aboveLayout.measure(width: w_width - 24)
        aboveLayout.interactions = LinkHooks.shared.globalLinkExecutor()

        let rect = NSMakeRect(0, 0, w_width, 40 + 20 + aboveLayout.layoutSize.height + 4)
        let panel = MenuPanelWindow(contentRect: rect, styleMask: [.fullSizeContentView], backing: .buffered, defer: false)
        panel._canBecomeMain = false
        panel._canBecomeKey = false
        panel.level = .popUpMenu
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false

        let reveal: (ContextAddReactionsListView & StickerFramesCollector) -> Void = { view in
            AppActions.perform(.previewSenderShowMessageEffectsWindow, context, (peerId, selectedItems, { sticker, fromRect in
                updateEffect(sticker.file.fileId.id, fromRect)
            }, view))
        }

        let available: [ContextReaction] = Array(reactions.map { value in
            .custom(value: .custom(value.effectSticker.fileId.id), fileId: value.effectSticker.fileId.id, value.effectSticker._parse(), isSelected: current?.effect.effectSticker.fileId.id == value.effectSticker.fileId.id)
        }.prefix(7))

        let reactionsView = ContextAddReactionsListView(frame: rect, context: context, list: available, add: { value, _, fromRect in
            if case let .custom(fileId) = value {
                updateEffect(fileId, fromRect)
            }
        }, radiusLayer: nil, revealReactions: reveal, aboveText: aboveLayout)
        panel.contentView?.addSubview(reactionsView)
        panel.contentView?.wantsLayer = true
        reactionsView.autoresizingMask = [.width, .height]
        return panel
    }
    hooks.makeDocumentPasteCoordinator = {
        PreviewSenderDocumentPasteCoordinatorAdapter()
    }
    hooks.canProcessPasteboard = InputPasteboardParser.canProccessPasteboard(_:context:)
    hooks.pasteboardAttributedText = InputPasteboardParser.attributedText
    hooks.pasteboardUrls = InputPasteboardParser.getPasteboardUrls(_:context:)
    hooks.swapEmojiQueryRange = { input in
        guard let state = textInputStateContextQueryRangeAndType(input, includeContext: false),
              state.1.contains(.swapEmoji) else { return nil }
        return state.0
    }
    hooks.verifyChatSendPayment = verifyChatSendPayment(for:header:information:ok:option:analyticsContext:successHandler:cancelHandler:dismissed:)
    hooks.transformAgentCaption = { peerId, state in
        guard let marked = ChatAgentMarkup.encode(state),
              let hook = ChatAgentHooks.shared.transform,
              let signal = hook(peerId, .caption, marked) else {
            return nil
        }
        return (marked, signal)
    }
    hooks.decodeAgentCaption = ChatAgentMarkup.decode(_:original:)
    hooks.makeAgentGlow = { host, rect, cornerRadius in
        PreviewSenderAgentGlowAdapter(host: host, rect: rect, cornerRadius: cornerRadius)
    }
    hooks.archiveResourceReady = { resource in
        archiver.archive(.resource(resource)) |> map { status in
            switch status {
            case .waiting, .fail, .none:
                return false
            default:
                return true
            }
        }
    }
    hooks.removeArchiveResource = { resource in
        archiver.remove(.resource(resource))
    }
    PreviewSenderChatHooks.install(hooks)
}
