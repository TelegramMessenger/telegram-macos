import ChatCore
import Cocoa
import ChatPermissions
import MediaRecorder
import LoomAppKit; import FoundationUtils
import SwiftSignalKit
import TelegramCore
import InputView
import RichTextEditorCore
import Postbox
import TelegramMedia
import TelegramContext
import InlineStickerLayer
import TelegramTheme
import TelegramUtils
import InAppSettings
import ChatHistoryModel
import InputTextView
import InputDataUI
import AppAnalytics
import ChatModeTypes
import LoomCore
import LoomUI

private extension TelegramEngine {
    func canStopTypingDraft(_ id: PeerAndThreadId) -> Signal<Bool, NoError> {
        let key = PostboxViewKey.typingDrafts(id)
        return account.postbox.combinedView(keys: [key]) |> map { views in
            let draft = (views.views[key] as? TypingDraftsView)?.typingDraft
            return draft?.attributes.contains { ($0 as? TypingDraftMessageAttribute)?.canStop == true } == true
        }
    }
}

public protocol ChatInputDelegate: AnyObject {
    func inputChanged(height: CGFloat, animated: Bool)
}

final class ChatInputLottieArtworkLayer: LoomHostedLayer {
    private let player = LottieLayerPlayer(frame: .zero)
    private let completion = MetaDisposable()
    private var backingScale: Int?
    var layer: CALayer { player.layer }

    deinit { completion.dispose() }

    func play(_ animation: LottieAnimation, onCompletion: @escaping (LottiePlayerState) -> Void) {
        completion.set(nil)
        player.set(animationForHost(animation), reset: true)
        let finished = player.state |> filter { $0 == .finished || $0 == .failed || $0 == .stoped } |> take(1) |> deliverOnMainQueue
        completion.set(finished.start(next: { [weak self] state in
            guard let self else { return }
            self.cancel()
            onCompletion(state)
        }))
    }

    func set(_ animation: LottieAnimation) { player.set(animationForHost(animation)) }

    private func animationForHost(_ animation: LottieAnimation) -> LottieAnimation {
        guard let backingScale, animation.backingScale != backingScale else { return animation }
        return animation.withUpdatedBackingScale(backingScale)
    }

    func cancel() {
        completion.set(nil)
        player.set(nil)
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        player.frameLayer?.frame = CGRect(origin: .zero, size: size)
        guard let scale = Int(exactly: scale), scale > 0 else { return }
        backingScale = scale
        player.updateBackingScale(scale)
    }
}

func chatInputNewsBar(_ state: ChatState, newsFeedEnabled: Bool, document: ChatInputDocumentHost? = nil) -> LoomRecord? {
    guard case let .newsChannel(data, _, _) = state else { return nil }
    return ChatInputRootPlanner.shared.resolve("newsBar", [.bool(newsFeedEnabled), .bool(data.isMember), .bool(data.isMuted)], document: document, cache: false)
}

public final class ChatInputView: NSObject {
    private static let owners = NSMapTable<NSView, ChatInputView>.weakToWeakObjects()

    static func owner(of view: NSView) -> ChatInputView? {
        owners.object(forKey: view)
    }

    public let view: LoomView
    public var frame: NSRect { document?.composerFrame ?? view.frame }
    public var bounds: NSRect { document?.composerBounds ?? view.bounds }
    private var window: NSWindow? { view.window }
    private var backingScaleFactor: CGFloat { view.backingScaleFactor }
    public var isHidden: Bool {
        get { view.isHidden }
        set { view.isHidden = newValue }
    }

    public func updateFrame(_ frame: NSRect, transition: ContainedViewLayoutTransition) {
        view.performPresentationUpdate {
            inDocumentBatch {
                if let document {
                    document.placeComposer(frame: frame, transition: transition)
                } else {
                    transition.updateFrame(view: view, frame: frame)
                }
                applyLayout(size: frame.size, transition: transition)
            }
        }
    }

    public func convertComposerPoint(_ point: NSPoint, to target: NSView?) -> NSPoint {
        let top = document?.composerCanvasBounds.maxY ?? bounds.height
        return view.convert(NSPoint(x: point.x, y: top - point.y), to: target)
    }

    private func convertComposerRect(_ rect: NSRect, to target: NSView?) -> NSRect {
        let canvas = document?.canvasRect(forComposer: rect) ?? NSRect(x: rect.minX, y: bounds.height - rect.maxY, width: rect.width, height: rect.height)
        return view.convert(canvas, to: target)
    }

    static func makeMessageEffectArtwork(frame: NSRect, context: LoomUIContext) -> (view: LoomView, playback: ChatInputLottieArtworkLayer)? {
        let playback = ChatInputLottieArtworkLayer()
        let source = LoomScreenSource.bundled(id: "chat.input.effect.preview", bundle: ChatInputPanelBundle.bundle)
        guard let document = try? source.bundledDocument() else { return nil }
        let view = LoomView(document: document, context: context, initialState: [
            "width": loomD(frame.width), "height": loomD(frame.height), "artworkOnly": true
        ], frame: frame, layers: { $0.style.image == "effect-window-artwork" ? playback : nil }, trust: .app)
        view.backgroundToken = "clear"
        view.acceptsFocus = false
        view.passesThroughNonInteractive = true
        return (view, playback)
    }

    private var bottomHeight: CGFloat = 0
    private let sendActivityDisposable = MetaDisposable(), presentationDisposable = MetaDisposable()
    public let ready = Promise<Bool>()
    public weak var delegate: ChatInputDelegate?
    public var chatInteraction: ChatInteraction {
        didSet {
            if oldValue !== chatInteraction {
                presentationDisposable.set(nil)
                updateMessageEffect(nil, animated: false)
            }
        }
    }

    let container: ChatInputDocumentComposer
    var accessory: ChatInputAccessoryProvider { container.accessory }
    public var sendButton: ChatInputSendProvider { container.sendControl }
    public var aiRewriteHeightFloor: CGFloat {
        get { container.aiRewriteHeightFloor }
        set { container.aiRewriteHeightFloor = newValue }
    }
    public var textFieldContainer: NSView { container.textFieldContainer }
    public var textView: InputEditingSession { container.textView }
    public var attachMorphRegion: ModalMorphRegion? { container.attach.morphRegion }

    public func showAttachmentTooltip(_ text: String) {
        let region = attachMorphRegion, anchor = region?.view ?? view
        LoomTooltip.show(at: .init(view: anchor, rect: region?.rect ?? document?.composerCanvasBounds ?? anchor.bounds), text: text)
    }
    public var textFieldShape: (rect: CGRect, radius: CGFloat) {
        if let shape = container.rootGlass.textShape(in: view) { return shape }
        let rect = view.convert(textFieldContainer.bounds, from: textFieldContainer)
        return (rect, min(18, rect.height / 2))
    }

    private var currentChatTheme: TelegramPresentationTheme?
    private var recordingPanel, dismissingRecordingPanel: ChatInputRecordingPanel?
    private var recordingFrame: NSRect?
    private var recordingSendCenter = NSPoint.zero
    private(set) var isTranscribing = false
    struct MessageEffectPreviewRequest {
        let generation: UUID
        let badgeKey: String
        weak var window: NSWindow?
        let chatLocation: ChatLocation

        func matches(generation: UUID, badgeKey: String?, window: NSWindow?, chatLocation: ChatLocation) -> Bool {
            guard let expectedWindow = self.window else { return false }
            return self.generation == generation && self.badgeKey == badgeKey && expectedWindow === window && self.chatLocation.peerId == chatLocation.peerId && self.chatLocation.threadId == chatLocation.threadId
        }
    }

    private var messageEffect: (key: String, artwork: LoomAnimatedEmoji)?
    private var selectedMessageEffect: AvailableMessageEffects.MessageEffect?
    private let messageEffectArtworkDisposable = MetaDisposable()
    private var messageEffectPlayer: (view: LoomView, playback: ChatInputLottieArtworkLayer)?
    private weak var messageEffectFlight: NSView?
    private var messageEffectPreviewGeneration = UUID()

    public let document: ChatInputDocumentHost?
    private var stateProvider: ChatInputStateProvider?
    private var selectionProvider: ChatInputSelectionProvider?
    public weak var actionChips: (any ChatInputActionChipsHost)?
    private var actionChipsOverhangReservation: UUID?
    public weak var dictationEnhance: ChatDictationEnhanceLoom?
    private var hasDictationEnhance: Bool { dictationEnhance?.isShown == true }
    private var hasActionChips: Bool { actionChips?.isShown == true }

    private let rtfAttachmentsDisposable = MetaDisposable()
    private var pasteCoordinator: (any ChatInputDocumentPasteCoordinator)?
    private let accessoryDisposable = MetaDisposable()
    private var pluginAccessory: ChatPluginHooks.InputAccessory?
    private var pluginAccessoryPeer: PeerId?
    private var pluginAccessoryPrefix = ""
    private let richDraftDisposable = MetaDisposable(), inlineRichDraftStoreDisposable = MetaDisposable()
    private var hasPendingInlineRichDraftStore = false
    private let incomingTypingDraftDisposable = MetaDisposable(), newsFeedAccessDisposable = MetaDisposable()
    private var newsFeedAccessObserved = false
    private var newsFeedAccess: Bool?
    private var incomingTypingDraftKey: PeerAndThreadId?
    private var canStopIncomingStreamingMessage = false
    private var glassMorphToken = 0
    private var glassMorphOutCompletion: (() -> Void)?
    private var replyMarkupLoom: ChatInputPartScreen?
    private let textInteractions: TextView_Interactions
    private var deletedRichDraft: (page: InstantPage, origin: AnalyticsContext)?
    private var markNextTextChangeToFalseActivity = false
    private var animatesInputLayout = true
    private var customSetupPanel: ChatCustomSetupPanel?

    static let inputSideInset: CGFloat = 12
    public static let inputBottomInset: CGFloat = 12, keyboardGlassBottomMargin: CGFloat = 12

    public var chatState: ChatState { setupState(container.chatState) }
    public var currentActionRegion: InteractionContentAnchor.Region? { sendButton.currentActionRegion }
    public func showEmojiTooltip(_ text: String) {
        let actions = container.actions
        if actions.buttonRegion("entertainments") != nil { actions.showTooltip(text, button: "entertainments") }
        else { LoomTooltip.show(at: .init(view: view, rect: document?.composerCanvasBounds ?? view.bounds), text: text) }
    }
    public func showActionTooltip(_ text: String) {
        guard currentActionRegion != nil else { return }
        sendButton.screen.tooltip(text, at: sendButton.active.rawValue)
    }

    private func inDocumentBatch(_ body: () -> Void) {
        if let document { document.batch(body) } else { body() }
    }

    private func refreshSendButton(presentation: ChatPresentationInterfaceState? = nil, hasRichDraft: Bool? = nil, animated: Bool) {
        let state = presentation ?? chatInteraction.presentation
        let sendState = ChatInputView.sendButtonState(
            from: state,
            hasRichDraft: hasRichDraft ?? (chatInteraction.richTextDraft != nil || container.hasStagedFiles),
            canStopIncomingStreamingMessage: canStopIncomingStreamingMessage, document: document
        )
        updateSendButton(sendState, animated: animated)
    }

    public func transcriptionFrame(in view: NSView) -> NSRect {
        textFieldContainer.convert(textFieldContainer.bounds, to: view)
    }

    public func setTranscribing(_ value: Bool, animated: Bool = false) {
        guard isTranscribing != value else { return }
        isTranscribing = value
        if value { container.dictationHeight.release() }
        sendButton.setDictating(value, animated: animated)
        if value { container.isTranscribing = true }
        finishGlassMorph()
        needUpdateChatState(with: chatState, false)
        updateInput(chatInteraction.presentation, prevState: chatInteraction.presentation, animated: false)
        container.updateLayout(transition: .immediate)
        container.rootGlass.stopAnimations()
        inputDidUpdateLayout(animated: false)
        if !value {
            container.isTranscribing = false
            refreshSendButton(animated: animated)
            container.dictationHeight.release()
            inputDidUpdateLayout(animated: animated)
        }
    }

    private func installDocument(_ document: ChatInputDocumentHost, composer: ChatInputDocumentComposer) {
        document.onBoost = { [weak self] count in self?.chatInteraction.boostToUnrestrict(.unblockText(count)) }
        document.extraSlots = { [weak self] in
            guard let self else { return .null }
            let recording = self.document?.placement("recording").flatMap { (self.recordingPanel ?? self.dismissingRecordingPanel)?.glass(at: $0.frame.origin) }
            return ["recording": recording ?? .null, "chips": self.actionChipsGlass()]
        }
        document.onPartsChange = { [weak view] in view?.needsLayout = true }
        let partLayers = document.view.hostedLayers
        document.view.hostedLayerFilter = {
            $0.style.image.hasPrefix("effect:") || $0.style.image == ChatInputBotMenuShared.artworkSource
        }
        document.view.hostedLayers = { [weak self] element in
            if let badge = self?.messageEffect, element.style.image == badge.key { return badge.artwork }
            return partLayers?(element)
        }
        composer.overlay = { [weak self] in self?.overlayPlacements() ?? ([:], []) }
        composer.updateRecordingLayout = { [weak self] content, transition in self?.updateRecordingLayout(content: content, transition: transition) }
        composer.bind(document: document, updatePlaceholder: { [weak self] in self?.updatePlaceholder() })
        self.stateProvider = ChatInputStateProvider(chatInteraction: chatInteraction, document: document)
    }

    private func overlayPlacements() -> (placements: [String: ChatInputDocumentPlacement], order: [String]) {
        let recorder = recordingPanel ?? dismissingRecordingPanel
        let plan = ChatInputRootPlanner.shared.resolve("overlayLayout", [
            loomD(bounds.width), loomD(bounds.height), ChatInputRootPlanner.rectValue(container.fieldFrame),
            .bool(selectionProvider != nil), .bool(stateProvider?.content != nil),
            recorder == nil ? .null : recordingFrame.map(ChatInputRootPlanner.rectValue) ?? .null
        ], document: document)
        let order = plan["order"]?.asList?.compactMap(\.asString) ?? []
        var result: [String: ChatInputDocumentPlacement] = [:]
        for key in order {
            if let frame = ChatInputRootPlanner.rect(plan[key]) { result[key] = ChatInputDocumentPlacement(frame: frame) }
        }
        let fieldRect = result["transcription"]?.frame ?? .zero
        if hasActionChips, let chips = actionChips {
            result["actionchips"] = ChatInputDocumentPlacement(frame: chips.actionChipsFrame(field: fieldRect))
        }
        if hasDictationEnhance, let enhance = dictationEnhance,
           let frame = enhance.placement?(fieldRect, enhance.anchor?(view) ?? fieldRect.midX, enhance.frameInContainer.size, backingScaleFactor, true) {
            result["dictation.enhance"] = ChatInputDocumentPlacement(frame: frame)
        }
        return (result, order)
    }

    private func updateRecordingLayout(content: NSRect, transition: ContainedViewLayoutTransition) {
        guard let panel = recordingPanel, let document else { return }
        let plan = ChatInputRootPlanner.shared.resolve("recordingLayout", [
            loomD(content.minX), loomD(content.minY), loomD(content.width), loomD(content.height),
            .bool(isTranscribing), loomD(sendButton.desiredSize.width), loomD(ChatInputMetrics.inputSideInset)
        ], document: document)
        guard let frame = ChatInputRootPlanner.rect(plan["frame"]) else { return }
        recordingFrame = frame
        recordingSendCenter = NSPoint(x: plan["centerX"]?.asDouble ?? 0, y: plan["centerY"]?.asDouble ?? 0)
        document.batch {
            panel.updateSendButtonCenter(recordingSendCenter, transition: transition)
            panel.updateLayout(size: frame.size, transition: transition)
        }
    }

    func fieldContains(windowPoint: NSPoint) -> Bool { document?.fieldContains(view.convert(windowPoint, from: nil)) ?? false }

    public var hostHitViewport: (() -> NSRect?)?

    public func reserveActionChipsOverhang(duration: Double) {
        let reservation = UUID()
        actionChipsOverhangReservation = reservation
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self, self.actionChipsOverhangReservation == reservation else { return }
            self.actionChipsOverhangReservation = nil
            self.view.needsLayout = true
        }
    }

    private func setAttachHidden(_ hidden: Bool) {
        guard container.attach.isHidden != hidden else { return }
        container.attach.isHidden = hidden
        container.publish(transition: nil)
    }

    private func updateOverhang() {
        guard let document else { return }
        let plan = ChatInputRootPlanner.shared.resolve("overhang", [
            .bool(hasActionChips), .bool(actionChipsOverhangReservation != nil), actionChips.map { loomD($0.actionChipsOverhangHeight) } ?? .null,
            .bool(actionChips?.fitsWithoutScrolling == true), .bool(hasDictationEnhance),
            loomD(dictationEnhance?.fieldGap ?? 0), .bool(document.hasPart(kind: "transcription.aura"))
        ], document: document)
        document.setOverhang(CGFloat(plan["height"]?.asDouble ?? 0))
        if hasActionChips { actionChips?.groupedGlass = plan["grouped"]?.isTruthy == true }
    }

    private func actionChipsGlass() -> Value {
        guard let chips = actionChips, chips.groupedGlass, let prefix = chips.actionChipsPartPrefix,
              let origin = document?.placement("actionchips")?.frame.origin else { return .null }
        return ["prefix": .string(prefix), "x": loomD(origin.x), "y": loomD(origin.y), "fade": .double(chips.actionChipsFadeDuration),
                "slots": .list(chips.glassSlots().map { slot in
                    ["id": .string(slot.id), "frame": ChatInputRootPlanner.rectValue(slot.frame), "radius": loomD(slot.radius),
                     "tint": slot.tint.map(ChatInputRootGlassLoomHost.tintValue) ?? .null]
                })]
    }

    public init(frame frameRect: NSRect, chatInteraction: ChatInteraction) {
        self.chatInteraction = chatInteraction
        let textInteractions = TextView_Interactions()
        self.textInteractions = textInteractions
        guard let composer = ChatInputDocumentComposer(frame: NSMakeRect(0, 0, NSWidth(frameRect), NSHeight(frameRect)), chatInteraction: chatInteraction, textInteractions: textInteractions) else {
            fatalError("ChatInputView: the Loom composer needs a LoomUI context")
        }
        self.container = composer
        let document = ChatInputDocumentHost(context: chatInteraction.context, frame: frameRect, textView: composer.textView)
        self.document = document
        self.view = document?.view ?? LoomView(document: LoomCore.Document(nodes: [LoomCore.Node(kind: .zstack, props: [])]), frame: frameRect)
        super.init()

        if let document {
            installDocument(document, composer: composer)
        } else {
            NSLog("ChatInputView: the Loom composer document failed to install; the composer area stays empty")
        }
        Self.owners.setObject(self, forKey: view)
        view.backgroundToken = "clear"
        view.acceptsFocus = false
        view.layer?.masksToBounds = false
        view.bypassesLoomParentResponder = true
        view.allowsHitTest = { [weak self] point in
            guard let self else { return false }
            return self.document?.allowsHit(at: point, viewport: self.hostHitViewport?()) ?? true
        }
        view.claimsUnhandledHit = { _ in true }
        let willChangeWindow = view.onWindowWillChange
        view.onWindowWillChange = { [weak self] window in
            self?.willMove(to: window)
            willChangeWindow?(window)
        }
        let changeWindow = view.onWindowChange
        view.onWindowChange = { [weak self] change in
            changeWindow?(change)
            if case .attachment = change { self?.didMoveToWindow() }
        }
        let hostLayout = view.onHostLayout
        view.onHostLayout = { [weak self] in
            hostLayout?()
            guard let self, self.document != nil else { return }
            self.updateOverhang()
            self.container.publish(transition: nil)
        }
        textView.context = chatInteraction.interactionContext
        textView.isSecretChat = chatInteraction.peerId.namespace == Namespaces.Peer.SecretChat || chatInteraction.presentation.peer?.isSecretChat == true
        textView.analyticsContextProvider = { [weak self] in self?.chatInteraction.captureAnalyticsContext() ?? Analytics.shared.unresolvedContext() }
        updateLocalizationAndTheme(theme: theme)

        textInteractions.inputDidUpdate = { [weak self] state in
            guard let self else { return }
            self.chatInteraction.voiceTranscription?.composerDidUpdate(state.textInputState())
            self.set(state)
            self.inputDidUpdateLayout(animated: self.animatesInputLayout)
        }
        textInteractions.processEnter = { [weak self] event in self?.textViewEnterPressed(event) ?? true }
        textInteractions.processPaste = { [weak self] pasteboard in self?.processPaste(pasteboard) ?? false }
        textInteractions.processAttriburedCopy = { LinkHooks.shared.globalLinkExecutor().copyAttributedString($0) }
        if let contents = chatInteraction.mode.customChatContents, let pattern = contents.pasteTokenPattern {
            textView.tokens = InputTextTokens(
                pattern: pattern,
                title: { [weak contents] in contents?.pasteTokenInfo($0)?.title },
                accessibilityLabel: { [weak contents] in contents?.pasteTokenInfo($0)?.accessibilityLabel },
                expanded: { [weak contents] in contents?.pasteTokenInfo($0)?.text },
                collapse: { [weak contents] in contents?.pasteToken(for: $0) }
            )
        }

        container.openRichEditor = { [weak self] in
            guard let self else { return }
            if #available(macOS 12, *) { ChatInputPanelHooks.shared.showRichTextEditor(self.chatInteraction, .empty, nil) }
        }
        container.sendRichDraft = { [weak self] in self?.sendInlineRichDraft() }
        chatInteraction.storePendingRichTextDraft = { [weak self] in
            guard let self, self.hasPendingInlineRichDraftStore else { return }
            self.cancelInlineRichDraftStore()
            self.storeInlineRichDraft(threadId: self.chatInteraction.chatLocation.threadId)
        }
        chatInteraction.flushRichTextDraft = { [weak self] in
            self?.cancelInlineRichDraftStore()
            guard let self, let preview = self.container.richDraftPreview, preview.isInlineEditing, let blocks = preview.currentOutgoing() else { return }
            let origin = self.chatInteraction.captureAnalyticsContext()
            let presentation = origin.beginPresentation()
            defer { presentation.end() }
            switch composeRichMessage(from: blocks, media: preview.currentMedia()) {
            case let .rich(page): self.chatInteraction.setRichTextDraft(page, analyticsContext: origin)
            case let .plain(text, entities):
                self.chatInteraction.setRichTextDraft(nil)
                if !text.isEmpty {
                    var attributes = chatTextAttributes(from: TextEntitiesMessageAttribute(entities: entities))
                    if origin.isExcluded || origin.scope?.isValid != true {
                        attributes.append(.analyticsExcluded(0 ..< text.length))
                    }
                    let restored = ChatTextInputState(inputText: text, selectionRange: text.length ..< text.length, attributes: attributes)
                    self.chatInteraction.update { $0.updatedInterfaceState { $0.withUpdatedInputState(restored) } }
                }
            case .empty: self.chatInteraction.setRichTextDraft(nil)
            }
        }
        container.richDraftHeightChanged = { [weak self] in self?.inputDidUpdateLayout(animated: true) }
        container.stagedFilesChanged = { [weak self] in self?.refreshSendButton(animated: true) }
        container.richDraftContentChanged = { [weak self] in self?.scheduleInlineRichDraftStore() }
        richDraftDisposable.set((chatInteraction.richTextDraftSignal |> deliverOnMainQueue).start(next: { [weak self] page in
            guard let self else { return }
            let shownPage = self.chatInteraction.presentation.textRestriction == nil ? page : nil
            if self.container.setRichDraft(shownPage, theme: self.currentChatTheme ?? theme) {
                self.inputDidUpdateLayout(animated: true)
            }
            self.refreshSendButton(hasRichDraft: shownPage != nil || self.container.hasStagedFiles, animated: true)
            if page != nil { self.deletedRichDraft = nil }
            self.updateRichDraftKeyHandlers()
        }))
        chatInteraction.reloadRichTextDraft()
        bindIncomingTypingDraft(for: chatInteraction.chatLocation, animated: false)
    }

    private func scheduleInlineRichDraftStore() {
        hasPendingInlineRichDraftStore = true
        let threadId = chatInteraction.chatLocation.threadId
        inlineRichDraftStoreDisposable.set((Signal<Void, NoError>.single(Void()) |> delay(0.5, queue: .mainQueue())).start(completed: { [weak self] in
            self?.storeInlineRichDraft(threadId: threadId)
        }))
    }

    private func cancelInlineRichDraftStore() {
        hasPendingInlineRichDraftStore = false
        inlineRichDraftStoreDisposable.set(nil)
    }

    private func storeInlineRichDraft(threadId: Int64?) {
        hasPendingInlineRichDraftStore = false
        guard let preview = container.richDraftPreview, preview.isInlineEditing, let blocks = preview.currentOutgoing() else { return }
        if let page = richTextInstantPage(from: blocks, media: preview.currentMedia()) {
            chatInteraction.storeRichTextDraftSnapshot(page, threadId: threadId)
        }
    }

    private func bindIncomingTypingDraft(for chatLocation: ChatLocation, animated: Bool) {
        let key = PeerAndThreadId(peerId: chatLocation.peerId, threadId: chatLocation.threadId)
        guard incomingTypingDraftKey != key else { return }
        incomingTypingDraftKey = key
        updateCanStopIncomingStreamingMessage(false, animated: animated)

        let signal: Signal<Bool, NoError> = chatInteraction.mode.customChatContents.map { contents in
            .single(contents.isAnswering) |> then(contents.kindUpdated |> deliverOnMainQueue |> map { contents.isAnswering })
        } ?? chatInteraction.interactionContext.engine.canStopTypingDraft(key)
        incomingTypingDraftDisposable.set((signal |> distinctUntilChanged |> deliverOnMainQueue).start(next: { [weak self] canStop in
            guard let self, self.incomingTypingDraftKey == key else { return }
            self.updateCanStopIncomingStreamingMessage(canStop, animated: true)
        }))
    }

    private func updateCanStopIncomingStreamingMessage(_ canStop: Bool, animated: Bool) {
        guard canStopIncomingStreamingMessage != canStop else { return }
        canStopIncomingStreamingMessage = canStop
        refreshSendButton(animated: animated)
    }

    private func updateSendButton(_ state: LoomRecord, animated: Bool) {
        guard !isTranscribing else { return }
        let wasInField = container.isSendButtonInField
        let hadState = sendButton.hasAppliedState
        let desiredChanged = sendButton.update(state: state, animated: animated)
        let plan = ChatInputRootPlanner.shared.resolve("sendMotion", [
            .bool(wasInField), .bool(container.isSendButtonInField), .bool(animated), .bool(hadState),
            .bool(window != nil), .bool(chatInteraction.presentation.state == .normal), .bool(desiredChanged)
        ], document: document)
        guard plan["layout"] == .bool(true) else { return }
        let duration = plan["duration"]?.asDouble ?? 0
        container.springsFieldMerge = plan["spring"] == .bool(true)
        defer { container.springsFieldMerge = false }
        if plan["moved"] == .bool(true) {
            let needed = height(for: frame.width)
            if duration > 0, let delegate, abs(needed - frame.height) > CGFloat(plan["threshold"]?.asDouble ?? 0) {
                delegate.inputChanged(height: needed, animated: true)
                return
            }
        }
        container.updateLayout(transition: duration > 0 ? .animated(duration: duration, curve: .easeOut) : .immediate)
    }

    private func removeRichDraftKeyHandlers() {
        let window = chatInteraction.interactionContext.window
        window.remove(object: self, for: .Return)
        window.remove(object: self, for: .Delete)
        window.remove(object: self, for: .Z, modifierFlags: [.command], forceCheckFlags: true)
        window.remove(object: self, for: .Z, modifierFlags: [.command, .shift], forceCheckFlags: true)
    }

    private func updateRichDraftKeyHandlers() {
        removeRichDraftKeyHandlers()
        guard chatInteraction.presentation.textRestriction == nil else { return }
        let window = chatInteraction.interactionContext.window
        let isInlineEditable: Bool
        if #available(macOS 12, *) { isInlineEditable = chatInteraction.richTextDraft != nil } else { isInlineEditable = false }

        if chatInteraction.richTextDraft != nil {
            window.set(handler: { [weak self] event -> KeyHandlerResult in
                guard let self, self.chatInteraction.richTextDraft != nil else { return .rejected }
                let silentResult = self.processRichDraftSilentSendShortcut(event)
                if silentResult != .rejected { return silentResult }
                if FastSettings.checkSendingAbility(keyCode: event.keyCode, modifierFlags: event.modifierFlags.rawValue, isKeyEvent: event.type == .keyDown || event.type == .keyUp) {
                    self.chatInteraction.sendMessage(false, nil, self.chatInteraction.presentation.messageEffect)
                    return .invoked
                }
                return .rejected
            }, with: self, for: .Return, priority: .high, modifierFlags: nil)

            if isInlineEditable {
                window.set(handler: { [weak self] _ -> KeyHandlerResult in
                    self?.container.richDraftPreview?.undoInline()
                    return .invoked
                }, with: self, for: .Z, priority: .high, modifierFlags: [.command])
                window.set(handler: { [weak self] _ -> KeyHandlerResult in
                    self?.container.richDraftPreview?.redoInline()
                    return .invoked
                }, with: self, for: .Z, priority: .high, modifierFlags: [.command, .shift])
            } else {
                window.set(handler: { [weak self] _ -> KeyHandlerResult in
                    guard let self, let draft = self.chatInteraction.richTextDraft else { return .rejected }
                    self.deletedRichDraft = (draft, self.chatInteraction.captureAnalyticsContext())
                    self.chatInteraction.setRichTextDraft(nil)
                    return .invoked
                }, with: self, for: .Delete, priority: .high, modifierFlags: nil)
            }
        } else if deletedRichDraft != nil {
            window.set(handler: { [weak self] _ -> KeyHandlerResult in
                guard let self, let draft = self.deletedRichDraft,
                      self.chatInteraction.presentation.effectiveInput.inputText.isEmpty else { return .rejected }
                self.deletedRichDraft = nil
                self.chatInteraction.setRichTextDraft(draft.page, analyticsContext: draft.origin)
                return .invoked
            }, with: self, for: .Z, priority: .high, modifierFlags: [.command])
        }
    }

    private func textLock(_ state: ChatPresentationInterfaceState) -> LoomRecord? {
        guard state.textRestriction != nil else { return nil }
        return ["boosts": state.textRestrictionBoosts.map { .int(Int($0)) } ?? .null,
                "allowed": .list(state.allowedSendingKinds.map(Value.string)),
                "color": .string(ChatInputAccessoryLoomContent.color((currentChatTheme ?? theme).colors.darkGrayText))]
    }

    public func set(_ state: Updated_ChatTextInputState) {
        guard chatInteraction.presentation.textRestriction == nil else { return }
        chatInteraction.updateEffectiveInputState(state.textInputState())
    }

    private func processRichDraftSilentSendShortcut(_ event: NSEvent) -> KeyHandlerResult {
        guard ChatSilentSendShortcut.matches(event) else { return .rejected }
        let window = chatInteraction.interactionContext.window
        if let input = window.firstResponder as? NSTextInputClient, input.hasMarkedText() { return .invokeNext }
        guard let responder = window.firstResponder as? NSView, responder.isDescendant(of: view) else { return .invokeNext }
        if !event.isARepeat, ChatSilentSendShortcut.isAvailable(for: chatInteraction) {
            chatInteraction.sendMessage(true, nil, chatInteraction.presentation.messageEffect)
        }
        return .invoked
    }

    public func textViewEnterPressed(_ event: NSEvent) -> Bool {
        let interaction = chatInteraction
        let context = interaction.interactionContext
        let silent = ChatSilentSendShortcut.matches(event)
        let transcription = interaction.voiceTranscription
        let length = textView.string().trimmed.length
        let plan = ChatInputRootPlanner.shared.resolve("returnKey", [[
            "silent": .bool(silent), "marked": .bool(silent && textView.hasMarkedText), "repeating": .bool(event.isARepeat),
            "silentAvailable": .bool(silent && !event.isARepeat && ChatSilentSendShortcut.isAvailable(for: interaction)),
            "sendShortcut": .bool(silent || FastSettings.checkSendingAbility(keyCode: event.keyCode, modifierFlags: event.modifierFlags.rawValue, isKeyEvent: event.type == .keyDown || event.type == .keyUp)),
            "transcribing": .bool(transcription?.isActive == true), "length": .int(length), "limit": .int(Int(interaction.maxInputCharacters)),
            "premium": .bool(context.isPremium), "premiumBlocked": .bool(context.premiumIsBlocked), "files": .bool(container.hasStagedFiles),
            "forwards": .bool(!interaction.presentation.interfaceState.forwardMessageIds.isEmpty), "editing": .bool(interaction.presentation.state == .editing)
        ]], document: document, cache: false)
        switch plan["action"]?.asString {
        case "ignore": break
        case "editTranscript": transcription?.perform(.edit)
        case "limit": LoomAppUI.info(plan["message"]?.asString ?? "", for: context.window)
        case "premiumLimit":
            LoomAppUI.ask(plan["message"]?.asString ?? "", ok: L.alert.ok, third: L.premium.getPremiumDouble, for: context.window) { answer in
                if answer.third { AppActions.perform(.featureShowPremiumLimit, context, (.caption(length), nil)) }
            }
        case "send":
            interaction.sendMessage(silent, nil, interaction.presentation.messageEffect)
            if interaction.peerIsAccountPeer {
                interaction.interactionContext.account.updateLocalInputActivity(peerId: interaction.activitySpace, activity: .typingText, isPresent: false)
            }
            markNextTextChangeToFalseActivity = true
        case "latest": interaction.scrollToLatest(true)
        default: return false
        }
        return true
    }

    public func height(for width: CGFloat) -> CGFloat {
        let keyboard = replyMarkupLoom?.isAttached == true ? container.keyboardHeight.map(loomD) : nil
        let appearance = ChatInputReplyKeyboardAppearance(chatInteraction.presentation, document: document)
        let plan = ChatInputRootPlanner.shared.resolve("planHeight", [
            loomD(contentHeight(for: width)), .bool(appearance.shown), keyboard ?? .null,
            loomD(Self.keyboardGlassBottomMargin), loomD(Self.inputBottomInset),
        ], document: document)
        bottomHeight = CGFloat(plan["bottom"]?.asDouble ?? 0)
        return CGFloat(plan["height"]?.asDouble ?? 0)
    }

    public var responder: NSResponder? { container.richDraftPreview?.editorResponder ?? textView.responder }

    public func updateInterface(with interaction: ChatInteraction) { inDocumentBatch { applyInterface(interaction) } }

    private func applyInterface(_ interaction: ChatInteraction) {
        chatInteraction = interaction
        sendButton.prepare()
        needUpdateChatState(with: chatState, false)
        needUpdateReplyMarkup(with: interaction.presentation, false)
        updateMessageEffect(interaction.presentation.interfaceState.messageEffect, animated: false)
        updateAdditions(interaction.presentation, false)

        var previousPresentation = interaction.presentation
        presentationDisposable.set((interaction.presentationUpdates |> deliverOnMainQueue).start(next: { [weak self] update in
            let previous = previousPresentation
            previousPresentation = update.value
            guard let self, previous !== update.value else { return }
            self.presentationDidChange(update.value, previous: previous, animated: update.animated)
        }))
        ready.set(accessory.nodeReady.get() |> map { _ in true } |> take(1))
        updateLayout(size: frame.size, transition: .immediate)
        updateInput(interaction.presentation, prevState: ChatPresentationInterfaceState(chatLocation: interaction.chatLocation, chatMode: interaction.mode), animated: false)
    }

    private var textPlaceholder: String {
        let state = chatInteraction.presentation
        let mode: String
        switch chatInteraction.mode {
        case .thread(.comments): mode = "comments"
        case .thread(.replies): mode = "replies"
        case .thread(.topic): mode = "topic"
        case let .customChatContents(contents):
            switch contents.kind {
            case .awayMessageInput: mode = "away"
            case .greetingMessageInput: mode = "greeting"
            case .quickReplyMessageInput: mode = "quickReply"
            case .welcomeMessages: mode = "welcome"
            case .searchHashtag: mode = "hashtag"
            case .htmlDemo: mode = "html"
            case .aiAssistant: mode = "assistant"
            }
        case .customLink: mode = "link"
        case .scheduled: mode = "scheduled"
        default: mode = "history"
        }
        let custom = chatInteraction.mode.customChatContents, peer = state.peer, reply = state.interfaceState.replyMessage
        let bot = (peer as? TelegramUser)?.botInfo
        let info: Value = [
            "mode": .string(mode), "stars": state.sendPaidMessageStars.map { .int(Int($0.value)) } ?? .null,
            "limit": custom?.messageLimit.map(Value.int) ?? .null, "history": state.historyCount.map(Value.int) ?? .null,
            "lockedReason": custom?.inputLockedReason.map(Value.string) ?? .null, "customPlaceholder": custom?.inputPlaceholder.map(Value.string) ?? .null,
            "peer": .bool(peer != nil), "restricted": .bool(state.textRestriction != nil), "normal": .bool(state.state == .normal),
            "document": .bool(document != nil), "forum": .bool(peer.map(peerIsChannelForum) == true),
            "asMessages": .bool((state.cachedData as? CachedChannelData)?.viewForumAsMessages.knownValue == true),
            "reply": .bool(reply != nil), "topic": reply?.associatedThreadInfo.map { .string($0.title) } ?? .null,
            "botForum": .bool(bot?.flags.contains(.hasForum) == true), "userManaged": .bool(bot?.flags.contains(.forumManagedByUser) == true),
            "thread": .bool(chatInteraction.chatLocation.threadId != nil), "edit": .bool(state.interfaceState.editState != nil),
            "keyboard": state.keyboardButtonsMessage?.replyMarkup?.placeholder.map(Value.string) ?? .null,
            "anonymous": .bool((peer as? TelegramChannel)?.hasPermission(.canBeAnonymous) == true),
            "channel": .bool(peer?.isChannel == true), "muted": .bool(peer.map { $0.isChannel && FastSettings.isChannelMessagesMuted($0.id) } == true),
            "account": .bool(chatInteraction.peerIsAccountPeer)
        ]
        return ChatInputRootPlanner.shared.resolve("placeholder", [info], document: document, cache: false)["text"]?.asString ?? ""
    }

    public func updateLocalizationAndTheme(theme: PresentationTheme) {
        let theme = theme as! TelegramPresentationTheme
        currentChatTheme = theme
        if document?.textLock != nil { document?.textLock = textLock(chatInteraction.presentation) }
        document?.scheduleSync()
        recordingPanel?.updateLocalizationAndTheme(theme: theme)
        container.rootGlass.update(chatTheme: theme)
        stateProvider?.updateLocalizationAndTheme(theme: theme)
        selectionProvider?.updateLocalizationAndTheme(theme: theme)
        container.updateLocalizationAndTheme(theme: theme)
        needUpdateReplyMarkup(with: chatInteraction.presentation, false)
        accessory.update(with: chatInteraction.presentation, context: chatInteraction.interactionContext, animated: false)
        let colors = chatInteraction.interactionContext.myPeer?.namePeerColor.map { chatInteraction.interactionContext.peerNameColors.get($0) } ?? .init(main: theme.colors.accent)
        let editor = ChatInputRootPlanner.shared.resolve("editorAppearance", [LoomSkinHost.chatMetrics(for: "chat.input")], document: document)
        textView.view.alignsCaretToText = editor["alignCaret"]?.isTruthy == true
        textView.inputTheme = theme.inputTheme.withUpdatedQuote(colors).withUpdatedPlaceholderColor(theme.colors[.init(stringValue: editor["placeholder"]?.asString ?? "") ?? .darkGrayText])
    }

    private func presentationDidChange(_ value: ChatPresentationInterfaceState, previous oldValue: ChatPresentationInterfaceState, animated: Bool) {
        inDocumentBatch { applyPresentationUpdate(value, oldValue: oldValue, animated: animated) }
    }

    private func applyPresentationUpdate(_ value: ChatPresentationInterfaceState, oldValue: ChatPresentationInterfaceState, animated: Bool) {
        container.actions.applyPresentation(value, oldValue: oldValue, animated: animated)
        let lhs = value.interfaceState, rhs = oldValue.interfaceState
        let keyboardMessageChanged = value.keyboardButtonsMessage?.id != oldValue.keyboardButtonsMessage?.id
            || value.keyboardButtonsMessage?.stableVersion != oldValue.keyboardButtonsMessage?.stableVersion
        let previousPreview = oldValue.urlPreview?.1
        let samePreviewMedia = (value.urlPreview?.1).map { current in
            previousPreview.map { current.isEqual(to: $0) } ?? false
        } ?? (previousPreview == nil)
        let changes: Value = [
            "location": .bool(value.chatLocation != oldValue.chatLocation),
            "peerLocation": .bool(value.chatLocation.peerId != oldValue.chatLocation.peerId),
            "threadLocation": .bool(value.chatLocation.threadId != oldValue.chatLocation.threadId),
            "restriction": .bool(value.textRestriction != oldValue.textRestriction),
            "boosts": .bool(value.textRestrictionBoosts != oldValue.textRestrictionBoosts),
            "restricted": .bool(value.textRestriction != nil),
            "allowedKinds": .bool(value.allowedSendingKinds != oldValue.allowedSendingKinds),
            "input": .bool(value.effectiveInput != oldValue.effectiveInput),
            "inputText": .bool(value.effectiveInput.inputText != oldValue.effectiveInput.inputText),
            "state": .bool(value.state != oldValue.state || value.reportMode != oldValue.reportMode),
            "pluginMounted": .bool(pluginAccessory != nil),
            "pluginAvailable": .bool(ChatPluginHooks.inputAccessory != nil),
            "stars": .bool(value.sendPaidMessageStars != oldValue.sendPaidMessageStars),
            "forwardMessages": .bool(!isEqualMessageList(lhs: lhs.forwardMessages, rhs: rhs.forwardMessages)),
            "forwardIds": .bool(lhs.forwardMessageIds != rhs.forwardMessageIds),
            "replyId": .bool(lhs.replyMessageId != rhs.replyMessageId),
            "edit": .bool(lhs.editState != rhs.editState),
            "previewURL": .bool(value.urlPreview?.0 != oldValue.urlPreview?.0),
            "previewDisabled": .bool(lhs.effectiveComposeDisableUrlPreview != rhs.effectiveComposeDisableUrlPreview),
            "previewMedia": .bool(!samePreviewMedia),
            "hiddenSenders": .bool(lhs.hideSendersName != rhs.hideSendersName),
            "hiddenCaptions": .bool(lhs.hideCaptions != rhs.hideCaptions),
            "linkPosition": .bool(lhs.linkBelowMessage != rhs.linkBelowMessage),
            "largeMedia": .bool(lhs.largeMedia != rhs.largeMedia),
            "peer": .bool(value.peer.flatMap(EnginePeer.init) != oldValue.peer.flatMap(EnginePeer.init)),
            "suggestedPost": .bool(lhs.suggestPost != rhs.suggestPost),
            "keyboardMessage": .bool(keyboardMessageChanged),
            "keyboardVisibility": .bool(!keyboardMessageChanged && ChatInputReplyKeyboardAppearance(value, document: document).shown != ChatInputReplyKeyboardAppearance(oldValue, document: document).shown),
            "effect": .bool(lhs.messageEffect != rhs.messageEffect)
        ]
        let plan = ChatInputRootPlanner.shared.resolve("root", [["presentationChanges": changes]], document: nil)
        if plan["rebindLocation"] == .bool(true) {
            bindIncomingTypingDraft(for: value.chatLocation, animated: animated)
            if plan["switchLocation"] == .bool(true) {
                if hasPendingInlineRichDraftStore { storeInlineRichDraft(threadId: oldValue.chatLocation.threadId) }
                cancelInlineRichDraftStore()
                container.richDraftPreview?.reseedEditorOnNextUpdate()
                deletedRichDraft = nil
                chatInteraction.reloadRichTextDraft()
                chatInteraction.loadPersistentRichTextDraft()
            }
        }
        refreshSendButton(presentation: value, animated: animated)

        if plan["textPermission"] == .bool(true) {
            if value.textRestriction != nil, container.richDraftPreview != nil {
                cancelInlineRichDraftStore()
                storeInlineRichDraft(threadId: value.chatLocation.threadId)
            }
            if container.setRichDraft(value.textRestriction == nil ? chatInteraction.richTextDraft : nil, theme: currentChatTheme ?? theme) {
                inputDidUpdateLayout(animated: animated)
            }
            updateRichDraftKeyHandlers()
        }
        if plan["refreshInput"] == .bool(true) {
            applyInput(value, prevState: oldValue, animated: animated, updatesLoomActions: false)
        }
        if plan["refreshPlugin"] == .bool(true) { refreshPluginAccessory() }
        if plan["refreshPlaceholder"] == .bool(true) { updatePlaceholder() }
        updateAttachments(value, animated)

        if plan["refreshAdditions"] == .bool(true) { updateAdditions(value, animated) }
        if plan["refreshState"] == .bool(true) { needUpdateChatState(with: value.state, animated) }

        if plan["refreshKeyboard"] == .bool(true) {
            needUpdateReplyMarkup(with: value, animated, previous: oldValue)
            inputDidUpdateLayout(animated: animated)
        }
        if plan["switchLocation"] == .bool(true) { updateMessageEffect(nil, animated: false) }
        if plan["refreshEffect"] == .bool(true) { updateMessageEffect(lhs.messageEffect, animated: animated) }
        if messageEffect != nil {
            document?.planningRuntime.handle("effectInput", [.bool(value.effectiveInput.inputText.isEmpty), .bool(lhs.editState != nil), .bool(animated)])
        }
    }

    private func willMove(to newWindow: NSWindow?) {
        if window != nil, window !== newWindow {
            cancelMessageEffectPreview()
            if messageEffect != nil { document?.planningRuntime.handle("effectLanded") }
        }
    }

    private func didMoveToWindow() {
        document?.viewportChanged()
        recordingPanel?.setWindow(window as? Window)
        refreshPluginAccessory()
    }

    public func refreshPluginAccessory() {
        guard pluginAccessory != nil || ChatPluginHooks.inputAccessory != nil else { return }
        let state = chatInteraction.presentation
        let peer = chatInteraction.peerId
        let input = state.effectiveInput.inputText.utf8.prefix(257)
        let prefix: String? = (window != nil && chatInteraction.mode == .history && state.state == .normal
            && chatInteraction.chatLocation.threadId == nil
            && permissionText(from: state.peer, for: .banSendText, cachedData: state.cachedData) == nil
            && input.first == 47 && input.count <= 256
            && input.dropFirst().allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95 })
            ? String(decoding: input, as: UTF8.self) : nil

        if let prefix, pluginAccessoryPeer == peer, let pluginAccessory, ChatPluginHooks.inputAccessory != nil, pluginAccessory.isActive() {
            if prefix != pluginAccessoryPrefix {
                pluginAccessoryPrefix = prefix
                pluginAccessory.updatePrefix(prefix)
            }
            return
        }
        let hadAccessory = pluginAccessory != nil
        pluginAccessory?.close()
        pluginAccessory = prefix.flatMap { ChatPluginHooks.inputAccessory?(chatInteraction.interactionContext, peer, $0) }
        pluginAccessoryPeer = pluginAccessory == nil ? nil : peer
        pluginAccessoryPrefix = prefix ?? ""
        if hadAccessory || pluginAccessory != nil {
            container.pluginAccessoryView = pluginAccessory?.slot.view
            if window != nil { inputDidUpdateLayout(animated: false) }
        }
    }

    static func messageEffectBadgeFrame(composerWidth: CGFloat, document: ChatInputDocumentHost? = nil) -> NSRect {
        let plan = ChatInputRootPlanner.shared.resolve("effectBadge", [loomD(composerWidth)], document: document)
        return ChatInputRootPlanner.rect(plan["frame"]) ?? .zero
    }

    private var messageEffectBadgeFrame: NSRect { Self.messageEffectBadgeFrame(composerWidth: bounds.width, document: document) }

    private func cancelMessageEffectPreview() {
        messageEffectPreviewGeneration = UUID()
        messageEffectArtworkDisposable.set(nil)
        messageEffectPlayer?.playback.cancel()
        messageEffectPlayer?.view.removeFromSuperview()
        messageEffectPlayer = nil
        messageEffectFlight?.removeFromSuperview()
        messageEffectFlight = nil
    }

    private func isCurrentMessageEffectPreview(_ request: MessageEffectPreviewRequest) -> Bool {
        let state = chatInteraction.presentation
        return request.matches(generation: messageEffectPreviewGeneration, badgeKey: messageEffect?.key, window: window, chatLocation: state.chatLocation)
            && state.interfaceState.messageEffect?.effect == selectedMessageEffect
    }

    private func updateMessageEffect(_ messageEffect: ChatInterfaceMessageEffect?, animated: Bool) {
        guard selectedMessageEffect != messageEffect?.effect else { return }
        cancelMessageEffectPreview()
        selectedMessageEffect = messageEffect?.effect
        self.messageEffect = nil
        document?.onEffectMenu = nil
        guard let messageEffect, let document else {
            document?.planningRuntime.handle("selectEffect", ["", true, false, false, .bool(animated)])
            return
        }
        let interaction = chatInteraction
        let context = interaction.interactionContext
        let file = messageEffect.effect.effectSticker._parse()
        let badgeKey = "effect:" + UUID().uuidString
        let sticker = InlineStickerItemLayer(account: context.account, file: file, size: NSMakeSize(16, 16), playPolicy: .onceEnd)
        self.messageEffect = (badgeKey, LoomAnimatedEmoji(sticker, respectsLiteMode: false))
        document.onEffectMenu = { [weak self, weak interaction] key, accessibility in
            guard let self, self.messageEffect?.key == key, let interaction, self.chatInteraction === interaction else { return }
            let event: NSEvent?
            if accessibility, let window = self.window {
                let frame = self.messageEffectBadgeFrame
                let center = self.convertComposerPoint(NSPoint(x: frame.midX, y: frame.midY), to: nil)
                event = NSEvent.mouseEvent(with: .leftMouseDown, location: center, modifierFlags: [],
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                           context: nil, eventNumber: 0, clickCount: 1, pressure: 0)
            } else {
                event = Platform.current.input.nativeEvent
            }
            guard let event else { return }
            _ = (interaction.sendMessageMenu(true) |> deliverOnMainQueue).startStandalone(next: { [weak self, weak interaction] menu in
                guard let self, self.messageEffect?.key == key, let interaction, self.chatInteraction === interaction, let menu else { return }
                guard let anchor = self.document?.view, anchor.window != nil else { return }
                ChatInputSendModel.presentSendMenu(menu, chatInteraction: interaction, event: event, anchor: anchor)
            })
        }
        let state = interaction.presentation
        let window = self.window as? Window
        document.planningRuntime.handle("selectEffect", [.string(badgeKey), .bool(state.effectiveInput.inputText.isEmpty),
            .bool(state.interfaceState.editState != nil), .bool(messageEffect.fromRect != nil && window != nil), .bool(animated)])
        guard let fromRect = messageEffect.fromRect, let window else { return }
        let request = MessageEffectPreviewRequest(generation: messageEffectPreviewGeneration, badgeKey: badgeKey, window: window, chatLocation: state.chatLocation)
        let frame = messageEffectBadgeFrame
        let layer = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext,
                                           emoji: .init(fileId: file.fileId.id, file: file, emoji: ""), size: frame.size)
        let toRect = convertComposerRect(frame, to: nil)
        messageEffectFlight = LoomParabola.animate(layer, fromPoint: NSPoint(x: fromRect.midX, y: fromRect.midY), toPoint: NSPoint(x: toRect.midX, y: toRect.midY), in: window, completion: { [weak self] _ in
            DispatchQueue.main.async { [weak self] in
                guard self?.isCurrentMessageEffectPreview(request) == true else { return }
                Platform.current.haptics.perform(.levelChange, performanceTime: .default)
                self?.document?.planningRuntime.handle("effectLanded")
            }
        })
        DispatchQueue.main.async { [weak self, weak interaction] in
            guard let self, self.isCurrentMessageEffectPreview(request), let interaction,
                  interaction.presentation.interfaceState.messageEffect?.fromRect == fromRect else { return }
            interaction.update { $0.updatedInterfaceState { $0.withRemovedEffectRect() } }
        }

        let animationFile = messageEffect.effect.effectAnimation?._parse()
        guard let resource = animationFile?.resource ?? file.premiumEffect?.resource else { return }
        let animationId = (animationFile ?? file).fileId.id
        let size = NSSize(width: 200, height: 200)
        let artwork = context.engine.resources.data(resource: EngineMediaResource(resource)) |> filter(\.isComplete) |> take(1) |> map { data -> LottieAnimation? in
            data.read().map {
                LottieAnimation(compressed: $0, key: .init(key: .bundle("_prem_effect_\(animationId)"), size: size, backingScale: Int(System.backingScale), mirror: false),
                                cachePurpose: .temporaryLZ4(.effect), playPolicy: .onceEnd)
            }
        } |> deliverOnMainQueue
        messageEffectArtworkDisposable.set(artwork.start(next: { [weak self, weak window] animation in
            guard let self, let content = window?.contentView, let animation, self.isCurrentMessageEffectPreview(request) else { return }
            let anchor = self.convertComposerRect(self.messageEffectBadgeFrame, to: content)
            let plan = ChatInputRootPlanner.shared.resolve("effectArtwork", [loomD(anchor.minX), loomD(anchor.minY), loomD(size.width), loomD(size.height)], document: self.document)
            guard let frame = ChatInputRootPlanner.rect(plan["frame"]),
                  let theme = self.document?.view.theme,
                  let player = Self.makeMessageEffectArtwork(frame: frame, context: LoomUIContext(theme: theme, localize: { $0 })) else { return }
            self.messageEffectPlayer = player
            content.addSubview(player.view)
            player.playback.play(animation) { [weak self, weak view = player.view] _ in
                view?.removeFromSuperview()
                if self?.messageEffectPlayer?.view === view { self?.messageEffectPlayer = nil }
            }
        }))
    }

    public func needUpdateReplyMarkup(with state: ChatPresentationInterfaceState, _ animated: Bool, previous: ChatPresentationInterfaceState? = nil) {
        guard let keyboardMessage = state.keyboardButtonsMessage, let attribute = keyboardMessage.replyMarkup, let document else { return }
        let appearance = ChatInputReplyKeyboardAppearance(state, document: document)
        let oldAppearance = previous.map { ChatInputReplyKeyboardAppearance($0, document: document) }
        let oldRows = previous?.keyboardButtonsMessage?.replyMarkup?.rows
        let plan = ChatInputRootPlanner.shared.resolve("replyMarkup", [
            .bool(oldAppearance?.shown == true), .bool(appearance.shown), .bool(attribute.flags.contains(.persistent)),
            .bool(oldRows.map { $0 != attribute.rows } == true), .bool(animated), .bool(window != nil), .bool(replyMarkupLoom?.isAttached == true)
        ], document: document)
        guard plan["load"] == .bool(true) else { return }
        let reuse = plan["reuse"] == .bool(true)
        guard let keyboard = reuse ? replyMarkupLoom : ChatInputPartScreen.keyboard(context: chatInteraction.context) else { return }
        keyboard.updateKeyboard(keyboardMessage, rows: attribute.rows, interactions: chatInteraction.processBotKeyboard(with: keyboardMessage),
                                theme: theme, width: replyMarkupWidth(for: frame.width), scale: window?.backingScaleFactor ?? System.backingScale)
        if !reuse {
            let fade = plan["fade"]?.asDouble ?? 0
            replyMarkupLoom?.detach(fade: fade)
            keyboard.attach(to: document, role: "keyboard", animated: fade > 0)
            replyMarkupLoom = keyboard
        }
        container.keyboardHeight = appearance.height
        if reuse, let presenter = keyboard.presenter, let scroll = presenter.view.element(id: presenter.prefix + "scroll") {
            presenter.view.scroll(scroll, toOffset: 0, animated: false)
        }
    }

    private func replyMarkupWidth(for width: CGFloat) -> CGFloat {
        CGFloat(ChatInputRootPlanner.shared.resolve("keyboardWidth", [loomD(width)], document: document)["width"]?.asDouble ?? 0)
    }

    private static func emptyBlock(_ state: ChatState) -> Bool {
        if case let .block(text) = state { return text.isEmpty }
        return false
    }

    static func stateKind(_ state: ChatState, reporting: Bool = false) -> String {
        switch state {
        case .normal: return "normal"
        case .editing: return "editing"
        case .recording: return "recording"
        case .selecting: return reporting ? "reporting" : "selecting"
        case .action: return "action"
        case .newsChannel: return "newsChannel"
        case .botStart: return "botStart"
        case .frozen: return "frozen"
        case .setup: return "setup"
        case .restricted: return "restricted"
        case .block: return "block"
        }
    }

    private func setupState(_ state: ChatState) -> ChatState {
        guard let panel = customSetupPanel, state == .normal || state == .editing else { return state }
        return .setup(panel)
    }

    public func setCustomSetupPanel(_ panel: ChatCustomSetupPanel?, animated: Bool) {
        guard customSetupPanel != panel else { return }
        let wasShown = customSetupPanel != nil
        customSetupPanel = panel
        if panel != nil, !wasShown, window?.firstResponder === textView.responder { window?.makeFirstResponder(nil) }
        needUpdateChatState(with: chatInteraction.presentation.state, animated)
    }

    public func contentHeight(for width: CGFloat) -> CGFloat { container.contentHeight(for: width) }

    private var canMorphGlass: Bool { window != nil && container.rootGlass.mergesGlass }

    private var glassMorphPanel: (any ChatInputMorphPanel)? {
        if let recordingPanel { return recordingPanel }
        if let selectionProvider { return selectionProvider }
        return stateProvider?.content == nil ? nil : stateProvider
    }

    private func morphSlots(_ panel: any ChatInputMorphPanel) -> ChatInputGlassSlots? {
        if panel is ChatInputRecordingPanel {
            guard let recordingFrame else { return nil }
            return panel.morphSlots?.converted(in: recordingFrame)
        }
        return panel.morphSlots?.converted(in: NSRect(origin: .zero, size: bounds.size))
    }

    private func morphGlassIn(from slots: ChatInputGlassSlots, fade: Double) {
        container.isHidden = false
        container.startGlass(at: slots)
        container.morphFadeIn(duration: fade)
    }

    private func morphGlassOut(into panel: (any ChatInputMorphPanel)?, from slots: ChatInputGlassSlots, transition: ContainedViewLayoutTransition, fade: Double) {
        guard let panel, morphSlots(panel) != nil else {
            container.contentHidden = true
            container.isHidden = true
            return
        }
        glassMorphToken += 1
        let token = glassMorphToken
        panel.setMorphGlassHidden(true)
        container.isHidden = false
        container.startGlass(at: slots)
        container.glassSlotsOverride = { [weak self, weak panel] in panel.flatMap { self?.morphSlots($0) } }
        container.morphFadeOut(duration: transition.duration, fadeOut: fade) { [weak self] in self?.completeGlassMorphOut(token) }
        glassMorphOutCompletion = { [weak self, weak panel] in
            guard let self else { return }
            self.container.glassSlotsOverride = nil
            self.container.clearMorphFade()
            self.container.contentHidden = true
            self.container.isHidden = true
            panel?.setMorphGlassHidden(false)
            self.container.updateLayout(transition: .immediate)
        }
        container.updateLayout(transition: transition)
    }

    private func completeGlassMorphOut(_ token: Int) {
        guard token == glassMorphToken else { return }
        finishGlassMorph()
    }

    private func finishGlassMorph() {
        guard let completion = glassMorphOutCompletion else { return }
        glassMorphOutCompletion = nil
        glassMorphToken += 1
        completion()
    }

    private func reverseGlassMorphOut() -> ChatInputGlassSlots? {
        guard glassMorphOutCompletion != nil, let slots = container.visibleGlassSlots() else { return nil }
        glassMorphOutCompletion = nil
        glassMorphToken += 1
        container.glassSlotsOverride = nil
        return slots
    }

    private func observeNewsFeedAccess() {
        guard !newsFeedAccessObserved else { return }
        newsFeedAccessObserved = true
        var isSubscribing = true
        newsFeedAccessDisposable.set(((AppActions.perform(.chatInterfaceNewsFeedEnabled, chatInteraction.context) ?? .single(false)) |> deliverOnMainQueue).start(next: { [weak self] isEnabled in
            guard let self else { return }
            let previous = chatInputNewsBar(self.chatState, newsFeedEnabled: self.newsFeedAccess == true, document: self.document)
            self.newsFeedAccess = isEnabled
            if !isSubscribing, chatInputNewsBar(self.chatState, newsFeedEnabled: isEnabled, document: self.document) != previous {
                self.needUpdateChatState(with: self.chatState, self.window != nil)
            }
        }))
        isSubscribing = false
    }

    private func newsFeatureState(_ state: ChatState) -> ChatState {
        guard case let .newsChannel(_, right, left) = state else { return state }
        observeNewsFeedAccess()
        guard let plan = chatInputNewsBar(state, newsFeedEnabled: newsFeedAccess == true, document: document),
              let title = plan["title"]?.asString else { return state }
        let accent = plan["accent"]?.isTruthy == true
        switch plan["action"]?.asString {
        case "mute", "unmute": return .action(title, { $0.toggleNotifications(nil) }, right: right, left: left, accent: accent)
        case "join": return .action(title, { $0.joinChannel() }, right: nil, left: nil, accent: accent)
        default: return state
        }
    }

    public func needUpdateChatState(with state: ChatState, _ animated: Bool) {
        let state = setupState(newsFeatureState(state))
        CATransaction.begin()

        let recording: ChatRecordingState?
        if case let .recording(recorder) = state { recording = recorder } else { recording = nil }
        let startsDictation = (recording as? ChatRecordingAudioState)?.startsDictation == true
        let facts: Value = [
            "kind": .string(Self.stateKind(state, reporting: self.chatInteraction.presentation.reportMode != nil)), "emptyBlock": .bool(Self.emptyBlock(state)),
            "animated": .bool(animated), "glass": .bool(canMorphGlass), "transcribing": .bool(isTranscribing),
            "starts": .bool(startsDictation), "wasRecording": .bool(recordingPanel != nil), "sendW": loomD(sendButton.desiredSize.width),
            "link": .bool(chatInteraction.mode.customChatLink != nil), "chips": .bool(container.hasChips)
        ]
        let plan = ChatInputRootPlanner.shared.resolve("transitionComposer", [facts], document: document)
        let morph: ContainedViewLayoutTransition = .animated(duration: plan["morphDuration"]?.asDouble ?? 0, curve: .easeOut)
        var morphInSlots: ChatInputGlassSlots?
        if plan["morphIn"] == .bool(true) {
            morphInSlots = reverseGlassMorphOut()
            if morphInSlots == nil, container.isHidden, let panel = glassMorphPanel, let slots = morphSlots(panel) {
                panel.setMorphGlassHidden(true)
                morphInSlots = slots
            }
        }
        finishGlassMorph()
        let inputVisibleSlots = plan["morphOut"] == .bool(true) && !container.isHidden ? container.visibleGlassSlots() : nil
        if let morphInSlots { morphGlassIn(from: morphInSlots, fade: plan["fadeIn"]?.asDouble ?? 0) }
        if animated { inputDidUpdateLayout(animated: animated) }
        if morphInSlots != nil { container.updateLayout(transition: morph) }

        let morphsOut = inputVisibleSlots != nil
        let chatInteraction = self.chatInteraction
        let fieldHidden = !morphsOut && plan["fieldHidden"] == .bool(true)
        textView.scrollView.isHidden = fieldHidden
        container.hidesChipControls = plan["dictation"] == .bool(true)
        container.fieldHidden = fieldHidden
        sendButton.isHidden = fieldHidden
        if fieldHidden { setAttachHidden(true) }
        else if case let .bool(hidden)? = plan["attach"] { setAttachHidden(hidden) }

        var dictationRecordingPanel: ChatInputRecordingPanel?
        if let document, let recorder = recording {
            if recordingPanel == nil, let panel = ChatInputRecordingPanel(chatInteraction: chatInteraction, recorder: recorder) {
                dismissingRecordingPanel = nil
                recordingFrame = nil
                panel.glassInset = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: CGFloat(plan["glassRight"]?.asDouble ?? 0))
                panel.sendCenterInWindow = { [weak self] in
                    guard let self, let frame = self.recordingFrame else { return nil }
                    return self.convertComposerPoint(NSMakePoint(frame.minX + self.recordingSendCenter.x, frame.maxY - self.recordingSendCenter.y), to: nil)
                }
                panel.updateLocalizationAndTheme(theme: currentChatTheme ?? theme)
                recordingPanel = panel
                panel.screen.attach(to: document, role: "recording", animated: animated)
                panel.setWindow(window as? Window)
                dictationRecordingPanel = panel
            }
        } else if let panel = recordingPanel {
            recordingPanel = nil
            if animated {
                dismissingRecordingPanel = panel
                panel.animateOut(completion: { [weak self, weak panel] in
                    panel?.setWindow(nil)
                    guard let self, let panel, self.dismissingRecordingPanel === panel else { return }
                    self.dismissingRecordingPanel = nil
                    self.container.publish(transition: nil)
                })
                panel.screen.detach(fade: ChatInputRecordingPanel.dismissFade)
            } else {
                panel.setWindow(nil)
                panel.screen.detach()
            }
        }

        if let document {
            if plan["selection"] == .bool(true) {
                if selectionProvider == nil, let provider = ChatInputSelectionProvider(chatInteraction: chatInteraction, theme: currentChatTheme ?? theme) {
                    selectionProvider = provider
                    provider.updateLayout(size: bounds.size, transition: .immediate)
                    provider.attach(to: document, animated: animated)
                }
            } else if let provider = selectionProvider {
                selectionProvider = nil
                provider.detach(animated: animated)
            }
        }

        stateProvider?.update(plan["panel"] == .bool(true) ? state : nil, animated: animated)
        stateProvider?.updateLayout(size: bounds.size, transition: .immediate)

        container.applyContent(plan, morphingOut: morphsOut)
        if plan["input"] == .bool(true), isTranscribing {
            container.updateLayout(transition: .immediate)
            container.rootGlass.stopAnimations()
        }
        if !morphsOut, case let .bool(hidden)? = plan["hidden"] { container.isHidden = hidden }
        if plan["resume"] == .bool(true), morphInSlots == nil {
            container.animateAppear(from: CGFloat(plan["from"]?.asDouble ?? 0), duration: plan["duration"]?.asDouble ?? 0, timingFunction: .spring)
        }
        if plan["recording"] == .bool(true) { inputDidUpdateLayout(animated: animated) }

        if morphsOut, let inputVisibleSlots { morphGlassOut(into: glassMorphPanel, from: inputVisibleSlots, transition: morph, fade: plan["fadeOut"]?.asDouble ?? 0) }

        document?.textLock = plan["lock"] == .bool(true) ? textLock(chatInteraction.presentation) : nil

        CATransaction.commit()
        dictationRecordingPanel?.startDictation()
    }

    private func restoreComposerSelection(_ selection: Range<Int>) {
        guard isTranscribing || chatInteraction.mode.customChatContents is ChatCustomComposer else { return }
        let length = textView.editorString.utf16.count
        let lower = max(0, min(selection.lowerBound, length))
        let range = NSRange(location: lower, length: max(lower, min(selection.upperBound, length)) - lower)
        if textView.selectedRange != range { textView.select(range) }
    }

    public func updateInput(_ state: ChatPresentationInterfaceState, prevState: ChatPresentationInterfaceState, animated: Bool = true) {
        applyInput(state, prevState: prevState, animated: animated, updatesLoomActions: true)
    }

    private func applyInput(_ state: ChatPresentationInterfaceState, prevState: ChatPresentationInterfaceState, animated: Bool, updatesLoomActions: Bool) {
        let plan = ChatInputRootPlanner.shared.resolve("editorState", [
            .string(Self.stateKind(state.state, reporting: state.reportMode != nil)), .bool(Self.emptyBlock(state.state)), .bool(isTranscribing), .bool(state.textRestriction != nil)
        ], document: document)
        if case let .bool(editable)? = plan["editable"] { textView.isEditable = editable }
        if case let .bool(hidden)? = plan["hidden"] { textView.scrollView.isHidden = hidden }
        let input = plan["lock"] == .bool(true) ? ChatTextInputState() : state.effectiveInput
        textView.interactions.inputIsEnabled = isEnabled()
        let prevAnimates = animatesInputLayout
        animatesInputLayout = animated && prevAnimates
        textView.set(input)
        animatesInputLayout = prevAnimates
        restoreComposerSelection(input.selectionRange)
        let placeholder = textPlaceholder
        if textView.placeholder != placeholder { updatePlaceholder(to: placeholder) }
        if prevState.effectiveInput.inputText.isEmpty || (state.effectiveInput != prevState.effectiveInput && state.effectiveInput.inputText.count != prevState.effectiveInput.inputText.count) {
            textView.scrollToCursor()
        }
        if chatInteraction.interactionContext.peerId != chatInteraction.peerId, let peer = chatInteraction.presentation.peer, !peer.isChannel && !markNextTextChangeToFalseActivity {
            sendActivityDisposable.set((Signal<Bool, NoError>.single(!state.effectiveInput.inputText.isEmpty) |> then(Signal<Bool, NoError>.single(false) |> delay(4.0, queue: Queue.mainQueue()))).start(next: { [weak self] isPresent in
                if let chatInteraction = self?.chatInteraction, let peer = chatInteraction.presentation.peer, !peer.isChannel && chatInteraction.presentation.state != .editing, chatInteraction.peerIsAccountPeer {
                    chatInteraction.interactionContext.account.updateLocalInputActivity(peerId: .init(peerId: peer.id, category: chatInteraction.mode.activityCategory(chatInteraction.chatLocation.threadId)), activity: .typingText, isPresent: isPresent)
                }
            }))
        }
        markNextTextChangeToFalseActivity = false
        if updatesLoomActions { container.actions.applyPresentation(state, oldValue: prevState, animated: animated) }
    }

    public func updateAdditions(_ state: ChatPresentationInterfaceState, _ animated: Bool = true) {
        accessory.update(with: state, context: chatInteraction.interactionContext, animated: animated)
        accessoryDisposable.set(accessory.nodeReady.get().start(next: { [weak self] animated in self?.updateAccesory(animated: animated) }))
        updatePlaceholder()
    }

    private func updatePlaceholder(to placeholder: String) {
        textView.placeholder = placeholder
        textView.setEditorAccessibilityLabel(placeholder)
    }

    public func updatePlaceholder() { updatePlaceholder(to: textPlaceholder) }

    private func updateAccesory(animated: Bool) {
        let plan = ChatInputRootPlanner.shared.resolve("measureAccessory", [loomD(container.fieldFrame.width)], document: document, cache: false)
        accessory.measureSize(CGFloat(plan["width"]?.asDouble ?? 0))
        inputDidUpdateLayout(animated: animated)
        if plan["scroll"] == .bool(true) { textView.scrollToCursor() }
    }

    public func updateAttachments(_ inputState: ChatPresentationInterfaceState, _ animated: Bool = true) {
        let plan = ChatInputRootPlanner.shared.resolve("attachments", [
            .bool(inputState.botMenu?.isEmpty == false), .bool(inputState.sendAsPeers?.isEmpty == false),
            .bool(inputState.state == .normal), .bool(container.sendAs?.isVisible == true), .bool(animated), .bool(window != nil)
        ], document: document, cache: false)
        let updated = container.setBotMenuVisible(plan["menu"] == .bool(true), animated: animated)
        let change = plan["change"] == .bool(true)
        if plan["show"] == .bool(true), let peers = inputState.sendAsPeers, let sendAs = container.prepareSendAs() {
            if change { sendAs.setVisible(true, animated: plan["animate"] == .bool(true)) }
            sendAs.update(peers, currentPeerId: inputState.currentSendAsPeerId ?? chatInteraction.interactionContext.peerId,
                          chatInteraction: chatInteraction, animated: animated, photoSize: CGFloat(plan["photo"]?.asDouble ?? 0))
        } else if change {
            container.sendAs?.setVisible(false, animated: animated)
        }
        if updated || change {
            let duration = plan["duration"]?.asDouble ?? 0
            updateLayout(size: frame.size, transition: duration > 0 ? .animated(duration: duration, curve: .easeOut) : .immediate)
        }
    }

    public func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        inDocumentBatch { applyLayout(size: size, transition: transition) }
    }

    private func applyLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        if let keyboard = replyMarkupLoom, keyboard.isAttached {
            keyboard.resizeKeyboard(width: replyMarkupWidth(for: size.width), transition: transition)
        }
        stateProvider?.updateLayout(size: size, transition: .immediate)
        selectionProvider?.updateLayout(size: size, transition: transition)
        container.setSize(size)
        container.bottomHeight = bottomHeight
        updateOverhang()
        container.updateLayout(transition: transition)
        guard let superview = view.superview else { return }
        let plan = ChatInputRootPlanner.shared.resolve("editorHeight", [loomD(superview.frame.height), loomD(backingScaleFactor)], document: document)
        if let maximum = plan["max"]?.asDouble { textInteractions.max_height = CGFloat(maximum) }
    }

    public func updateFloatingColumnAnchor(_ anchor: NSPoint?, transition: ContainedViewLayoutTransition) {
        recordingPanel?.updateColumnAnchor(anchor, transition: transition)
    }

    private func sendInlineRichDraft() {
        if let blocks = container.richDraftPreview?.currentOutgoing(), !richTextOutgoingHasContent(blocks) {
            _ = LoomToast.present(ToastRequest(text: L.chatInput.emptyMessageError, theme: currentChatTheme ?? theme), for: chatInteraction.interactionContext.window)

            return
        }
        chatInteraction.sendMessage(false, nil, chatInteraction.presentation.messageEffect)
    }

    public func inputDidUpdateLayout(animated: Bool) { delegate?.inputChanged(height: height(for: frame.width), animated: animated) }

    static func sendButtonState(
        from value: ChatPresentationInterfaceState,
        hasRichDraft: Bool = false,
        canStopIncomingStreamingMessage: Bool = false,
        document: ChatInputDocumentHost? = nil
    ) -> LoomRecord {
        let input = value.inputForSending
        var request: Value = .null
        if case let .contextRequestResult(peer, data)? = value.inputQueryResult {
            request = ["name": peer.addressName.map(Value.string) ?? .null, "text": .string(input.inputText), "data": .bool(data != nil)]
        }
        let facts: Value = [
            "request": request, "restricted": .bool(value.textRestriction != nil), "draft": .bool(hasRichDraft),
            "timeout": value.slowMode?.timeout.map { .int(Int($0)) } ?? .null, "boostRestricted": .bool(value.restrictedByBoosts),
            "boosts": .int(Int(value.boostNeed)), "edit": .bool(value.interfaceState.editState != nil), "editing": .bool(value.state == .editing),
            "text": .bool(!input.inputText.isEmpty), "typed": .bool(!value.interfaceState.inputState.inputText.isEmpty),
            "forwards": .bool(!value.interfaceState.forwardMessageIds.isEmpty), "forwardCount": .int(value.interfaceState.forwardMessages.count),
            "link": .bool(value.chatMode.customChatLink != nil), "canStop": .bool(canStopIncomingStreamingMessage),
            "custom": .bool(value.chatMode.customChatContents is ChatCustomComposer), "stars": value.sendPaidMessageStars.map { .int(Int($0.value)) } ?? .null
        ]
        return ChatInputRootPlanner.shared.resolve("sendState", [facts], document: document, cache: request == .null)
    }

    public func makeFirstResponder() { window?.makeFirstResponder(responder) }

    deinit {
        messageEffectArtworkDisposable.dispose()
        cancelMessageEffectPreview()
        sendActivityDisposable.dispose()
        pluginAccessory?.close()
        if hasPendingInlineRichDraftStore { storeInlineRichDraft(threadId: chatInteraction.chatLocation.threadId) }
        [inlineRichDraftStoreDisposable, accessoryDisposable, rtfAttachmentsDisposable].forEach { $0.dispose() }
        pasteCoordinator?.dispose()
        [richDraftDisposable, incomingTypingDraftDisposable, newsFeedAccessDisposable].forEach { $0.dispose() }
        removeRichDraftKeyHandlers()
        presentationDisposable.dispose()
    }

    public func isEnabled() -> Bool {
        let presentation = chatInteraction.presentation
        let custom = chatInteraction.mode.customChatContents
        return ChatInputRootPlanner.shared.resolve("inputAccess", [
            .string(Self.stateKind(chatState, reporting: presentation.reportMode != nil)), .bool(presentation.interfaceState.editState.map { $0.loadingState != .none } ?? false),
            .bool(isTranscribing), .bool(presentation.textRestriction != nil), .bool(custom?.kind == .welcomeMessages),
            custom?.messageLimit.map(Value.int) ?? .null, presentation.historyCount.map(Value.int) ?? .null
        ], document: document)["enabled"]?.isTruthy == true
    }

    static func pasteboardHasMedia(_ pasteboard: PlatformPasteboard) -> Bool {
        let types = pasteboard.types
        return types.contains(.fileURL) || types.contains(.png) || types.contains(.tiff) || types.contains(PlatformPasteboardType("public.jpeg"))
    }

    public func processPaste(_ pasteboard: PlatformPasteboard) -> Bool {
        let analyticsContext = chatInteraction.captureAnalyticsContext()
        let interaction = chatInteraction
        defer { DispatchQueue.main.async { [weak self] in self?.textView.scrollToCursor() } }
        guard let window = window as? Window, chatState == .normal || chatState == .editing else { return chatState != .normal }

        if #available(macOS 12, *), interaction.interactionContext.appConfiguration.isRichTextEditorEnabled, !interaction.assistantLayout {
            if let refData = pasteboard.data(forType: PlatformPasteboardType("TelegramRichTextMessageRefPboardType")), let ref = String(data: refData, encoding: .utf8) {
                let parts = ref.split(separator: ":").compactMap { Int64($0) }
                if parts.count == 3 {
                    ChatInputPanelHooks.shared.showRichTextEditor(interaction, .refetching(MessageId(peerId: PeerId(parts[0]), namespace: Int32(clamping: parts[1]), id: Int32(clamping: parts[2]))), nil)
                    return true
                }
            }
            if let data = pasteboard.data(forType: PlatformPasteboardType("TelegramRichTextMessagePboardType")), let document = try? JSONDecoder().decode(Document.self, from: data) {
                ChatInputPanelHooks.shared.showRichTextEditor(interaction, .seeding(document), nil)
                return true
            }
            if let data = pasteboard.data(forType: .richTextEditorFragment), let document = try? JSONDecoder().decode(Document.self, from: data), !document.blocks.isEmpty {
                ChatInputPanelHooks.shared.showRichTextEditor(interaction, .seeding(document), nil)
                return true
            }
        }
        if let string = pasteboard.string(forType: .string) {
            interaction.update { current in
                if let disabled = current.interfaceState.effectiveComposeDisableUrlPreview, disabled.lowercased() == string.lowercased() {
                    return current.updatedInterfaceState { $0.withUpdatedEffectiveComposeDisableUrlPreview(nil) }
                }
                return current
            }
        }
        if let contents = interaction.mode.customChatContents, interaction.presentation.interfaceState.editState == nil, !ChatInputView.pasteboardHasMedia(pasteboard), let string = pasteboard.string(forType: .string), let token = contents.pasteToken(for: string) {
            textView.typeText(token)
            return true
        }
        let result = ChatInputPanelHooks.shared.processPasteboard(pasteboard, interaction, window)
        if result {
            if let document, document.textLock != nil {
                document.pasteIntoDisallow()
                textFieldContainer.shake(beep: true)
                return true
            }
            if let data = pasteboard.data(forType: PlatformPasteboardType("TelegramTextPboardType")), let decoded = try? AdaptedPostboxDecoder().decode(ChatTextInputState.self, from: data) {
                interaction.appendText(decoded.unique(isPremium: interaction.interactionContext.isPremium).textInputState())
                return true
            }
            if let imported = ChatInputPanelHooks.shared.pasteboardRichText(pasteboard) {
                if pasteCoordinator == nil { pasteCoordinator = ChatInputPanelHooks.shared.makeDocumentPasteCoordinator() }
                pasteCoordinator?.paste(imported, interaction: interaction) { [weak self, weak interaction] paste, insert in
                    guard let self, let interaction else { return }
                    let attachments = paste.attachments
                    let attachmentAction = interaction.captureDeferredSendAction()
                    guard !attachments.isEmpty else { insert(paste.state); return }
                    let journey = interaction.makeMediaAnalyticsJourney(context: analyticsContext, entry: .clipboard, mode: .media)
                    journey?.preparing()
                    self.rtfAttachmentsDisposable.set((prepareTextAttachments(attachments) |> deliverOnMainQueue).start(next: { [weak self] urls in
                        if !urls.isEmpty, attachmentAction.takeIfCurrent(), let interaction = self?.chatInteraction {
                            interaction.showPreviewSender(urls, true, paste.state, analyticsContext: analyticsContext, journey: journey)
                        } else if urls.isEmpty {
                            journey?.fail(.preparation)
                        }
                    }))
                }
                return true
            }
        }
        return !result
    }
}
