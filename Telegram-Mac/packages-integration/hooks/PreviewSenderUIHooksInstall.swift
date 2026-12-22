import ChatCore
import Cocoa
import AppAnalytics
import TelegramHelpers
import ChatHistoryModel
import InputDataUI
import InputView
import InputTextView
import LoomAppKit; import FoundationUtils
import TelegramCore
import Postbox
import SwiftSignalKit
import PreviewSenderUI
import ImageCanvasUI
import EntertainmentUI
import ChatUI
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramMedia

private final class ImageCanvasEntertainment {
    private static var cached: ImageCanvasEntertainment?

    let entertainment: LoomScreenHost
    let chatInteraction: ChatInteraction
    private weak var context: AccountContext?
    private let accountsDisposable = MetaDisposable()

    private init(context: AccountContext) {
        self.context = context
        self.chatInteraction = ChatInteraction(chatLocation: .peer(PeerId(0)), context: context)
        self.entertainment = EntertainmentPanel.make(size: NSMakeSize(350, 350), context: context, mode: .common)
        EntertainmentPanel.binding(self.entertainment)?.update(with: chatInteraction)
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
    private let entertainment: LoomScreenHost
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
        let interactions = EntertainmentPanel.binding(entertainment)?.interactions
        interactions?.sendSticker = { _, _, _, _ in }
        interactions?.sendAnimatedEmoji = { _, _, _, _, _ in }
        interactions?.sendEmoji = { _, _ in }
        interactions?.sendGIF = { _, _, _ in }
        interactions?.dragItem = nil
    }

    func show(for control: LoomPresentationHost, select: @escaping (EditImageCanvasStickerPick) -> Void, drag: @escaping (EditImageCanvasStickerDrag) -> Void) {
        let interactions = EntertainmentPanel.binding(entertainment)?.interactions
        let pick: (EntertainmentDragItem) -> Void = { [weak self] item in
            guard let self else { return }
            self.pick(item, disposable: self.disposable, select: select)
            self.entertainment.closePopover()
        }
        interactions?.sendSticker = { file, _, _, _ in pick(.file(file)) }
        interactions?.sendAnimatedEmoji = { item, _, _, _, _ in pick(.file(item.file._parse())) }
        interactions?.sendEmoji = { emoji, _ in pick(.emoji(emoji)) }
        interactions?.sendGIF = { file, _, _ in pick(.file(file)) }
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
        LoomPopovers.show(entertainment, for: control, inset: inset, isStatic: true)
    }

    func close() {
        entertainment.closePopover()
    }

    private func pick(_ item: EntertainmentDragItem, disposable: MetaDisposable, select: @escaping (EditImageCanvasStickerPick) -> Void) {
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

    private func renderGif(_ file: TelegramMediaFile, disposable: MetaDisposable, select: @escaping (EditImageCanvasStickerPick) -> Void) {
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
        disposable.set(disposableSet)
    }

    private func render(_ file: TelegramMediaFile, disposable: MetaDisposable, select: @escaping (EditImageCanvasStickerPick) -> Void) {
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
        disposable.set((combineLatest(image, animation) |> take(1) |> deliverOnMainQueue).start(next: { image, animation in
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
        signal = chatMessageSticker(postbox: account.postbox, file: reference, small: false, scale: 1.0, fetched: true)
    } else {
        let isVideo = file.fileName == "webm-preview" || file.isVideoSticker
        signal = chatMessageAnimatedSticker(postbox: account.postbox, file: reference, small: false, scale: 1.0, size: aspectSize,
            fetched: true, thumbAtFrame: 0, isVideo: isVideo)
    }
    let arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: aspectSize, boundingSize: aspectSize, scale: 1.0)
    return signal |> filter { $0.data.fullSizeComplete } |> map { data -> CGImage? in
        return data.execute(arguments, data.data)?.makeImage()
    } |> filter { $0 != nil } |> take(1)
}

extension ChatAgentGlow: @retroactive PreviewSenderAgentGlowHost {
    public func show() {}
}

extension ChatDocumentPasteCoordinator: @retroactive PreviewSenderDocumentPasteCoordinator {
    public func paste(_ signal: Signal<RichTextPaste, NoError>, chatSession: any PreviewSenderChatSession, completion: @escaping (RichTextPaste, (Updated_ChatTextInputState) -> Void) -> Void) {
        guard let interaction = chatSession.contextUnderlyingObject as? ChatInteraction else { return }
        paste(signal, interaction: interaction, completion: completion)
    }
}

extension ChatMediaLayoutParameters: @retroactive PreviewSenderMediaParametersHost {}

extension ChatLoomAttachmentPreview: @retroactive PreviewSenderMediaContentViewHost {
    public func update(with media: Media, size: NSSize, parameters: (any PreviewSenderMediaParametersHost)?) {
        update(media: media, size: size, parameters: parameters as? ChatMediaLayoutParameters)
    }
}

extension GroupedLayout: @retroactive PreviewSenderGroupedLayoutHost {
    public func measure(_ size: NSSize, preview: Bool) {
        measure(size, spacing: 4, preview: preview)
    }
}

private final class PreviewSenderChatSessionAdapter: PreviewSenderChatSession {
    let chatInteraction: ChatInteraction
    let contextChatInteraction: ChatInteraction
    let inputContextHelper: InputContextHelper
    private let contextQuery = ChatContextQuerySubscription()
    private var lastQueryResult: ChatPresentationInputQueryResult?

    init(_ chatInteraction: ChatInteraction) {
        self.chatInteraction = chatInteraction
        let contextInteraction = ChatInteraction(chatLocation: chatInteraction.chatLocation, context: chatInteraction.interactionContext)
        self.contextChatInteraction = contextInteraction
        self.inputContextHelper = InputContextHelper(chatInteraction: contextInteraction)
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

    func appendContextText(_ text: Updated_ChatTextInputState) {
        _ = contextChatInteraction.appendText(text)
    }

    func replaceContextMention(peer: Peer, in textInputState: ChatTextInputState) {
        let state = contextChatInteraction.presentation.state
        let updated = state == .normal || state == .editing ? textInputState.replacingMention(with: peer) : nil
        setContextEffectiveInput(updated ?? textInputState)
    }

    func setContextMovePeerToInput(_ handler: @escaping (Peer) -> Void) {
        contextChatInteraction.movePeerToInput = handler
    }

    func observeContextUpdates(_ handler: @escaping (ChatTextInputState, ChatTextInputState, Bool, Bool) -> Void) -> Disposable {
        var previousContext = contextChatInteraction.presentation
        let updates: Signal<ChatPresentationUpdate, NoError> = contextChatInteraction.presentationUpdates
        let contextUpdates = updates |> distinctUntilChanged(isEqual: {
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
        let updates: Signal<ChatPresentationUpdate, NoError> = chatInteraction.presentationUpdates
        let chatUpdates = updates |> distinctUntilChanged(isEqual: {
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
        guard let peer = chatInteraction.peer, let (range, types, _) = textInputStateContextQueryRangeAndType(state, includeContext: false),
              types.contains(.emoji) || types.contains(.emojiFast) || (types.contains(.mention) && (peer.isGroup || peer.isSupergroup)) else {
            disposeContextQuery()
            applyQueryResult(nil, animated: true, hostView: hostView, anchorView: anchorView)
            return
        }
        let text = String(state.inputText[range])
        let input: ChatPresentationInputQuery = types.contains(.emoji) || types.contains(.emojiFast)
            ? .emoji(text, firstWord: !types.contains(.emoji)) : .mention(query: text, includeRecent: false)
        let query = chatContextQueryForSearchMention(chatLocations: [chatInteraction.chatLocation], input, currentQuery: contextQuery.current, context: context, filter: .filterSelf(includeNameless: true, includeInlineBots: false))
        contextQuery.subscribe(query) { [weak self] transform in
            guard let self else { return }
            self.applyQueryResult(transform(self.lastQueryResult), animated: true, hostView: hostView, anchorView: anchorView)
        }
    }

    func disposeContextQuery() {
        contextQuery.cancel()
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
    hooks.makeMediaContentView = { media, context in
        ChatLoomAttachmentPreview.forSender(context: context, kind: ChatLoomMediaView.kind(for: media))
    }
    hooks.mediaContentIdentifier = { media in
        ChatLoomMediaView.kind(for: media).rawValue
    }
    hooks.mediaContentSize = { media, width in
        ChatLayoutUtils.contentSize(for: media, with: width)
    }
    hooks.makeMediaParameters = { media, isSpoiler, payAmount in
        let parameters = ChatMediaLayoutParameters(presentation: .empty, media: media)
        parameters.forceSpoiler = isSpoiler || payAmount != nil
        parameters.payAmount = payAmount
        return parameters
    }
    hooks.makeGroupedLayout = { messages in
        GroupedLayout(messages)
    }
    hooks.makeMessageEffectsPanel = { context, peerId, reactions, selectedItems, current, resolvedTheme, aboveText, openPremium, updateEffect in
        let width = ContextAddReactionsListView.width(for: reactions.count, maxCount: 7, allowToAll: true)
        let w_width = width + 20
        let aboveText = ContextAddReactionsListView.premiumHint(aboveText, width: w_width, presentation: resolvedTheme, openPremium: openPremium)

        let rect = NSMakeRect(0, 0, w_width, 40 + 20 + aboveText.frame.height + 4)
        let panel = MenuPanelWindow(contentRect: rect, styleMask: [.fullSizeContentView], backing: .buffered, defer: false)
        panel._canBecomeMain = false
        panel._canBecomeKey = false
        panel.level = .popUpMenu
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false

        let reveal: (StickerFrameSource) -> Void = { view in
            ReactionsWindowController(context as! AccountContext, peerId: peerId, selectedItems: selectedItems.map { .init(source: $0.source, style: $0.type) }, react: { sticker, fromRect in
                updateEffect(sticker.file.fileId.id, fromRect)
            }, moveTop: true, mode: .messageEffects).show(view)
        }

        let available: [ContextReaction] = Array(reactions.map { value in
            .custom(value: .custom(value.effectSticker.fileId.id), fileId: value.effectSticker.fileId.id, value.effectSticker._parse(), isSelected: current?.effect.effectSticker.fileId.id == value.effectSticker.fileId.id)
        }.prefix(7))

        let reactionsView = ContextAddReactionsListView.make(frame: rect, context: context, list: available, add: { value, _, fromRect in
            if case let .custom(fileId) = value {
                updateEffect(fileId, fromRect)
            }
        }, revealReactions: reveal, aboveText: aboveText)
        panel.contentView?.addSubview(reactionsView)
        panel.contentView?.wantsLayer = true
        reactionsView.autoresizingMask = [.width, .height]
        return panel
    }
    hooks.makeDocumentPasteCoordinator = {
        ChatDocumentPasteCoordinator()
    }
    hooks.canProcessPasteboard = InputPasteboardParser.canProccessPasteboard(_:context:)
    hooks.pasteboardRichText = InputPasteboardParser.richText
    hooks.pasteboardUrls = InputPasteboardParser.getPasteboardUrls(_:context:)
    hooks.swapEmojiQueryRange = swapEmojiQueryRange
    hooks.verifyChatSendPayment = verifyChatSendPayment(for:header:information:ok:option:analyticsContext:successHandler:cancelHandler:dismissed:)
    hooks.transformAgentCaption = { account, peerId, state in
        guard let marked = ChatAgentMarkup.encode(state),
              let hook = ChatAgentHooks.shared.transformInAccount,
              let signal = hook(account, peerId, .caption, marked) else {
            return nil
        }
        return (marked, signal)
    }
    hooks.decodeAgentCaption = ChatAgentMarkup.decode(_:original:)
    hooks.makeAgentGlow = { host, rect, cornerRadius in
        ChatAgentGlow(layer: host, rect: rect, cornerRadius: cornerRadius, environment: telegramLoomUI)
    }
    hooks.archiveResourceReady = { resource in
        archiver.archive(.resource(resource), startIfNeeded: true) |> map { status in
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
