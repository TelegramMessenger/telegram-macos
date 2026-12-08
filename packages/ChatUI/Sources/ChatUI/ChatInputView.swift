import Cocoa
import ChatPermissions
import MediaRecorder
import TGUIKit
import SwiftSignalKit
import TelegramCore
import InputView
import RichTextEditorCore
import Postbox
import ColorPalette
import TelegramMedia
import TelegramContext
import InlineStickers
import TelegramTheme
import TelegramUtils
import TelegramMediaUtils
import InAppSettings
import ChatHistoryModel
import AlertsUI
import InputTextView
import FeatureNavigation
import InputDataUI
import InlineStickerLayer
import AppAnalytics
import ChatModeTypes

public protocol ChatInputDelegate : AnyObject {
    func inputChanged(height:CGFloat, animated:Bool);
}

public final class InputMessageEffectView : Control {
    
    
    public class RadialGradientView: View {
        
        public override func draw(_ layer: CALayer, in context: CGContext) {
            super.draw(layer, in: context)
            
            let colorSpace = CGColorSpaceCreateDeviceRGB()

            let colors = [theme.colors.background.cgColor, theme.colors.background.withAlphaComponent(0).cgColor] as CFArray

            guard let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 1.0]) else { return }

            let center = CGPoint(x: bounds.midX, y: bounds.midY)
            let radius = min(bounds.width, bounds.height) / 2

            context.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: .drawsBeforeStartLocation)
        }
    }
    
    public let view: InlineStickerView
    private let gradient: RadialGradientView = RadialGradientView(frame: NSMakeRect(0, 0, 20, 20))
    public init(account: Account, file: TelegramMediaFile, size: NSSize) {
        self.view = .init(account: account, file: file, size: size, playPolicy: .onceEnd)
        super.init(frame: NSMakeSize(size.width, 20).bounds)
        self.layer?.masksToBounds = false
        addSubview(gradient)
        addSubview(view)
        scaleOnClick = true
    }
    
    public required init(frame frameRect: NSRect) {
        fatalError("init(coder:) has not been implemented")
    }
    
    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    static func badgeFrame(size: NSSize, composerWidth: CGFloat) -> NSRect {
        NSRect(x: composerWidth - size.width - 10, y: 5, width: size.width, height: size.height)
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, userInteractionEnabled, (layer?.opacity ?? 1) > 0, frame.contains(point) else { return nil }
        return self
    }

    public override func layout() {
        super.layout()
        gradient.center()
        view.center()
    }
}

enum ChatInputNewsBar: Equatable {
    case news
    case mute(isMuted: Bool)
    case join
}

func chatInputNewsBar(_ state: ChatState, newsFeedEnabled: Bool) -> ChatInputNewsBar? {
    guard case let .newsChannel(data, _, _) = state else {
        return nil
    }
    if newsFeedEnabled {
        return .news
    }
    return data.isMember ? .mute(isMuted: data.isMuted) : .join
}

struct ChatInputTextLock: Equatable {
    let restriction: String
    let boosts: Int32?
    let allowed: [String]
    let color: String
}

public class ChatInputView: View {

    private var standart:CGFloat = 40.0
    private var bottomHeight:CGFloat = 0

    
    private let sendActivityDisposable = MetaDisposable()
    private let presentationDisposable = MetaDisposable()
    public let ready = Promise<Bool>()
    public weak var delegate:ChatInputDelegate?
    public var chatInteraction: ChatInteraction {
        didSet {
            if oldValue !== chatInteraction {
                presentationDisposable.set(nil)
                updateMessageEffect(nil, animated: false)
            }
        }
    }

    private(set) var container: any ChatInputComposing

    var accessory: any ChatInputAccessoryPart { container.accessoryPart }
    var sendButton: any ChatInputSendControlling { container.sendControl }
    public var textFieldContainer: View { container.textFieldContainer }
    public var textView: UITextView { container.textView }

    var attachMorphSource: NSView? {
        composer?.attach.morphSource
    }

    public var inputRowGlassContainer: (NSView & GlassEffectContainer)? { container.inputRowGlassContainer }

    public var attachGhost: LiquidGlassView? {
        get { container.attachGhost }
        set { container.attachGhost = newValue }
    }
    public var textGhost: LiquidGlassView? {
        get { container.textGhost ?? container.rootGlass?.ghost(.text) }
        set { container.textGhost = newValue }
    }
    public var voiceGhost: LiquidGlassView? {
        get { container.voiceGhost }
        set { container.voiceGhost = newValue }
    }
    public var botMenuGhost: LiquidGlassView? {
        get { container.botMenuGhost }
        set { container.botMenuGhost = newValue }
    }
    public var keyboardGhost: LiquidGlassView? {
        get { container.keyboardGhost }
        set { container.keyboardGhost = newValue }
    }


    private var composer: ChatInputDocumentComposer? { container as? ChatInputDocumentComposer }


    private var messageActionsPanelView: MessageActionsPanelView?

    /// Latest chat theme passed in via `updateLocalizationAndTheme`. Stored
    /// so paths that create subviews on-the-fly (e.g. `setState` instantiating
    /// `MessageActionsPanelView` when the user enters selection mode) can
    /// apply the chat palette immediately instead of waiting for the next
    /// theme pass and flashing the global app colours.
    private var currentChatTheme: TelegramPresentationTheme?
    private var recordingPanelView: ChatInputRecordingView?
    private var recordingPanel: ChatInputRecordingPanel?
    private var dismissingRecordingPanel: ChatInputRecordingPanel?
    private var recordingFrame: NSRect?
    private(set) var isTranscribing = false
    private var dictationHeight: ChatDictationHeightHold {
        get { container.dictationHeight }
        set { container.dictationHeight = newValue }
    }

    func transcriptionFrame(in view: NSView) -> NSRect {
        return textFieldContainer.convert(textFieldContainer.bounds, to: view)
    }

    func setTranscribing(_ value: Bool, animated: Bool = false) {
        guard isTranscribing != value else { return }
        isTranscribing = value
        if value {
            dictationHeight.release()
        }
        sendButton.setDictating(value, animated: animated)
        if value {
            container.isTranscribing = true
        }
        finishGlassMorph()
        needUpdateChatState(with: chatState, false)
        updateInput(chatInteraction.presentation, prevState: chatInteraction.presentation, animated: false)
        container.updateLayout(transition: .immediate)
        for ghost in [attachGhost, container.textGhost, voiceGhost, botMenuGhost, keyboardGhost].compactMap({ $0 }) {
            ghost.layer?.removeAllAnimations()
            ghost.appearanceContainer.layer?.removeAllAnimations()
            ghost.effectView.layer?.removeAllAnimations()
        }
        container.rootGlass?.stopAnimations()
        inputDidUpdateLayout(animated: false)
        if !value {
            container.isTranscribing = false
            let sendState = ChatInputView.sendButtonState(
                from: chatInteraction.presentation,
                hasRichDraft: chatInteraction.richTextDraft != nil || container.hasStagedFiles,
                canStopIncomingStreamingMessage: canStopIncomingStreamingMessage
            )
            updateSendButton(sendState, animated: animated)
            dictationHeight.release()
            inputDidUpdateLayout(animated: animated)
        }
    }

    private var stateView: ChatInputStateView?
    private var disallowText: Control?
    private var disallowAction: (() -> Void)?
    private var shownTextLock: ChatInputTextLock?
    struct MessageEffectPreviewRequest {
        let generation: UUID
        weak var badge: NSView?
        weak var window: NSWindow?
        let chatLocation: ChatLocation

        func matches(generation: UUID, badge: NSView?, window: NSWindow?, chatLocation: ChatLocation) -> Bool {
            guard let expectedBadge = self.badge, let expectedWindow = self.window else { return false }
            return self.generation == generation && expectedBadge === badge && expectedWindow === window && self.chatLocation.peerId == chatLocation.peerId && self.chatLocation.threadId == chatLocation.threadId
        }
    }

    final class MessageEffectArtworkView: LottiePlayerView {
        private let playbackObservation = MetaDisposable()

        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        func play(_ animation: LottieAnimation, onCompletion: @escaping () -> Void) {
            let terminalState = state
            |> filter { $0 == .finished || $0 == .failed || $0 == .stoped }
            |> deliverOnMainQueue
            |> take(1)
            playbackObservation.set(terminalState.start(next: { [weak self] _ in
                guard let self else { return }
                self.removeFromSuperview()
                onCompletion()
            }))
            set(animation)
        }

        deinit {
            playbackObservation.dispose()
        }
    }

    private var messageEffect: InputMessageEffectView?
    private var selectedMessageEffect: AvailableMessageEffects.MessageEffect?
    private let messageEffectArtworkDisposable = MetaDisposable()
    private var messageEffectPlayer: MessageEffectArtworkView?
    private weak var messageEffectFlight: NSView?
    private var messageEffectPreviewGeneration = UUID()

    private(set) var document: ChatInputDocumentHost?
    private var stateProvider: ChatInputStateProvider?
    private var selectionProvider: ChatInputSelectionProvider?

    private func installDocument(_ composer: ChatInputDocumentComposer) -> Bool {
        guard let document = ChatInputDocumentHost(context: chatInteraction.context, root: self, textView: composer.textView, fieldHost: composer.fieldHost) else { return false }
        document.extraSlots = { [weak self] in
            (self?.recordingGlassSlots() ?? []) + (self?.actionChipsGlassSlots() ?? [])
        }
        document.onPartsChange = { [weak self] in
            self?.needsLayout = true
        }
        document.view.frame = bounds
        super.addSubview(document.view)
        self.document = document
        composer.overlay = { [weak self] in
            self?.overlayPlacements() ?? ([:], [])
        }
        composer.updateRecordingLayout = { [weak self] content, transition in
            self?.updateRecordingLayout(content: content, transition: transition)
        }
        composer.bind(document: document, root: self, mount: { [weak self] view in
            self?.addSubview(view)
        })
        let stateProvider = ChatInputStateProvider(chatInteraction: chatInteraction)
        stateProvider.attach(to: document)
        self.stateProvider = stateProvider
        return true
    }

    private func overlayPlacements() -> (placements: [String: ChatInputDocumentPlacement], order: [String]) {
        var result: [String: ChatInputDocumentPlacement] = [:]
        let height = bounds.height
        let fill = ChatInputDocumentPlacement(frame: bounds.size.bounds)
        if selectionProvider != nil {
            result["selection"] = fill
        }
        if stateProvider?.content != nil {
            result["state"] = fill
        }
        if let recordingFrame, recordingPanel != nil || dismissingRecordingPanel != nil {
            result["recording"] = ChatInputDocumentPlacement(frame: ChatInputDocumentLayout.container(recordingFrame, height: height))
        }
        if let field = composer?.fieldFrame {
            let fieldRect = ChatInputDocumentLayout.container(field, height: height)
            result["transcription"] = ChatInputDocumentPlacement(frame: fieldRect)
            if hasActionChips {
                result["actionchips"] = ChatInputDocumentPlacement(frame: ChatActionChipsLoom.frame(field: fieldRect))
            }
            if hasDictationEnhance, let enhance = dictationEnhance {
                let width = enhance.frameInContainer.width
                let anchorX = enhance.anchor?(self) ?? fieldRect.midX
                let x = max(fieldRect.minX + 6, min(anchorX - width / 2, fieldRect.maxX - width - 6))
                let frame = NSMakeRect(floorToScreenPixels(backingScaleFactor, x), fieldRect.minY - ChatInputView.dictationEnhanceHeight - ChatInputView.dictationEnhanceGap, width, ChatInputView.dictationEnhanceHeight)
                result["dictation.enhance"] = ChatInputDocumentPlacement(frame: frame)
            }
        }
        return (result, ["actionchips", "dictation.enhance", "transcription", "selection", "state", "recording"])
    }

    private func updateRecordingLayout(content: NSRect, transition: ContainedViewLayoutTransition) {
        guard let panel = recordingPanel, let document else { return }
        let height = isTranscribing ? content.height : standart
        let frame = ChatInputDocumentLayout.recordingFrame(content: content, height: height)
        recordingFrame = frame
        document.batch {
            let center = NSPoint(x: frame.width - sendButton.desiredSize.width / 2, y: height - standart / 2)
            panel.updateSendButtonCenter(center, transition: transition)
            panel.updateLayout(size: frame.size, transition: transition)
        }
    }

    func fieldContains(windowPoint: NSPoint) -> Bool {
        guard let document else { return false }
        return document.fieldContains(convert(windowPoint, from: nil))
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        guard let document, !isHidden else {
            return super.hitTest(point)
        }
        let local = convert(point, from: superview)
        if let hit = messageEffect?.hitTest(local) {
            return hit
        }
        guard document.liveFrame.contains(local) else {
            return nil
        }
        if !bounds.contains(local) {
            let docPoint = document.view.convert(local, from: self)
            return document.view.interactiveElement(at: docPoint) != nil ? document.hitTest(local) : nil
        }
        return document.hitTest(local)
    }

    weak var actionChips: ChatActionChipsLoom?
    private var actionChipsOverhangReservation: UUID?

    func reserveActionChipsOverhang(duration: Double) {
        let reservation = UUID()
        actionChipsOverhangReservation = reservation
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self, self.actionChipsOverhangReservation == reservation else { return }
            self.actionChipsOverhangReservation = nil
            self.needsLayout = true
        }
    }
    weak var dictationEnhance: ChatDictationEnhanceLoom?

    private var hasDictationEnhance: Bool {
        guard let enhance = dictationEnhance else { return false }
        return enhance.isShown
    }

    private static let dictationEnhanceHeight: CGFloat = 28
    private static let dictationEnhanceGap: CGFloat = 8
    private static let transcriptionAuraOutset: CGFloat = 30

    private func setAttachHidden(_ hidden: Bool) {
        if let composer {
            guard composer.attach.isHidden != hidden else { return }
            composer.attach.isHidden = hidden
            composer.publish(transition: nil)
        }
    }

    private func updateOverhang() {
        guard let document else { return }
        var overhang: CGFloat = 0
        if hasActionChips || actionChipsOverhangReservation != nil {
            overhang = max(overhang, ChatActionChipsLoom.height + ChatActionChipsLoom.gap)
        }
        if hasDictationEnhance {
            overhang = max(overhang, ChatInputView.dictationEnhanceHeight + ChatInputView.dictationEnhanceGap)
        }
        if document.hasPart(kind: "transcription.aura") {
            overhang = max(overhang, ChatInputView.transcriptionAuraOutset)
        }
        document.setOverhang(overhang)
        if let chips = actionChips, hasActionChips {
            chips.groupedGlass = chips.fitsWithoutScrolling
        }
    }

    private var hasActionChips: Bool {
        guard let chips = actionChips else { return false }
        return chips.isShown
    }

    private func recordingGlassSlots() -> [ChatInputDocumentGlassSlot] {
        guard let panel = recordingPanel ?? dismissingRecordingPanel, let origin = document?.placement("recording")?.frame.origin else { return [] }
        return panel.glassSlots().map { slot in
            ChatInputDocumentGlassSlot(id: slot.id, frame: slot.frame.offsetBy(dx: origin.x, dy: origin.y), radius: min(slot.frame.width, slot.frame.height) / 2, motion: panel.glassMotion, visible: slot.visible, usesDefaultTint: true)
        }
    }

    private func actionChipsGlassSlots() -> [ChatInputDocumentGlassSlot] {
        guard let chips = actionChips, chips.groupedGlass, let part = chips.screen.part, part.attached,
              let origin = document?.placement("actionchips")?.frame.origin else { return [] }
        return chips.glassSlots().map { slot in
            ChatInputDocumentGlassSlot(id: part.prefix + slot.id, frame: slot.frame.offsetBy(dx: origin.x, dy: origin.y),
                                       radius: slot.radius, motion: .immediate, visible: true, tint: slot.tint, exitFade: ChatActionChipsLoom.fadeDuration)
        }
    }

    private let rtfAttachmentsDisposable = MetaDisposable()
    private let richTextImportDisposable = ChatDocumentPasteCoordinator()
    private let accessoryDisposable:MetaDisposable = MetaDisposable()
    private var pluginAccessory: ChatPluginHooks.InputAccessory?
    private var pluginAccessoryPeer: PeerId?
    private var pluginAccessoryPrefix = ""
    private let richDraftDisposable = MetaDisposable()
    private let inlineRichDraftStoreDisposable = MetaDisposable()
    private var hasPendingInlineRichDraftStore = false
    private let incomingTypingDraftDisposable = MetaDisposable()
    private let newsFeedAccessDisposable = MetaDisposable()
    private var newsFeedAccessObserved = false
    private var newsFeedAccess: Bool?
    private var incomingTypingDraftKey: PeerAndThreadId?
    private var canStopIncomingStreamingMessage = false
    private var sendAsHiddenByState = false
    private var glassMorphToken: Int = 0
    private var glassMorphOutCompletion: (() -> Void)?

    private static let glassMorphTransition: ContainedViewLayoutTransition = .animated(duration: ChatInputSendModel.fieldMotionDuration, curve: .easeOut)
    private static let glassMorphFadeOut: Double = 0.08
    private static let glassMorphFadeIn: Double = 0.12


    private var replyMarkupModel:ReplyMarkupNode?
    private var replyMarkupLoom: ChatInputKeyboardLoomHost?
    private var replyMarkupContent: ReplyMarkupContainerView?
    public override var isFlipped: Bool {
        return false
    }

    public static let maxBottomHeight = ReplyMarkupNode.rowHeight * 5 + ReplyMarkupNode.buttonHeight / 2
    public static let keyboardGlassBottomMargin: CGFloat = 12

    private let textInteractions: TextView_Interactions


    public init(frame frameRect: NSRect, chatInteraction:ChatInteraction) {
        self.chatInteraction = chatInteraction

        let textInteractions = TextView_Interactions()
        self.textInteractions = textInteractions
        let containerFrame = NSMakeRect(0, 0, NSWidth(frameRect), NSHeight(frameRect))
        guard let composer = ChatInputDocumentComposer(frame: containerFrame, chatInteraction: chatInteraction, textInteractions: textInteractions) else {
            fatalError("ChatInputView: the Loom composer needs a LoomUI context")
        }
        self.container = composer

        super.init(frame: frameRect)

        if !ChatInputDocumentHost.isAvailable(context: chatInteraction.context) || !installDocument(composer) {
            NSLog("ChatInputView: the Loom composer document failed to install; the composer area stays empty")
        }

        self.textView.context = chatInteraction.interactionContext
        self.textView.isSecretChat = chatInteraction.peerId.namespace == Namespaces.Peer.SecretChat || chatInteraction.presentation.peer?.isSecretChat == true
        self.textView.analyticsContextProvider = { [weak self] in
            self?.chatInteraction.captureAnalyticsContext() ?? Analytics.shared.unresolvedContext()
        }

        self.animates = true

        self.layer?.masksToBounds = false

        self.background = .clear

        updateLocalizationAndTheme(theme: theme)

        textInteractions.inputDidUpdate = { [weak self] state in
            guard let `self` = self else {
                return
            }
            self.chatInteraction.voiceTranscription?.composerDidUpdate(state.textInputState())
            self.set(state)
            self.inputDidUpdateLayout(animated: self.animatesInputLayout)
        }
        
        textInteractions.processEnter = { [weak self] event in
            return self?.textViewEnterPressed(event) ?? true
        }
        textInteractions.processPaste = { [weak self] pasteboard in
            return self?.processPaste(pasteboard) ?? false
        }
        textInteractions.processAttriburedCopy = { attributedString in
            return LinkHooks.shared.globalLinkExecutor().copyAttributedString(attributedString)
        }
        if let contents = chatInteraction.mode.customChatContents, let pattern = contents.pasteTokenPattern {
            self.textView.tokens = InputTextTokens(pattern: pattern, title: { [weak contents] token in
                return contents?.pasteTokenInfo(token)?.title
            }, accessibilityLabel: { [weak contents] token in
                return contents?.pasteTokenInfo(token)?.accessibilityLabel
            }, expanded: { [weak contents] token in
                return contents?.pasteTokenInfo(token)?.text
            }, collapse: { [weak contents] text in
                return contents?.pasteToken(for: text)
            })
        }

        // Top-right expand affordance → open the current input in the rich editor.
        container.openRichEditor = { [weak self] in
            guard let self = self else { return }
            if #available(macOS 12, *) {
                showRichTextEditor(chatInteraction: self.chatInteraction)
            }
        }
        // Return inside the inline editor → send (sendMessage flushes the editor into the draft first).
        container.sendRichDraft = { [weak self] in
            self?.sendInlineRichDraft()
        }
        chatInteraction.storePendingRichTextDraft = { [weak self] in
            guard let self, self.hasPendingInlineRichDraftStore else {
                return
            }
            self.cancelInlineRichDraftStore()
            self.storeInlineRichDraft(threadId: self.chatInteraction.chatLocation.threadId)
        }
        // Just before any send reads the stored draft, write the live inline-editor content into it (or into
        // the composer text when the content reduced to plain) — so the send button posts the edited content.
        chatInteraction.flushRichTextDraft = { [weak self] in
            self?.cancelInlineRichDraftStore()
            guard let self = self, let preview = self.container.richDraftPreview, preview.isInlineEditing,
                  let blocks = preview.currentOutgoing() else { return }
            let origin = self.chatInteraction.captureAnalyticsContext()
            let presentation = origin.beginPresentation()
            defer { presentation.end() }
            switch composeRichMessage(from: blocks, media: preview.currentMedia()) {
            case let .rich(page):
                self.chatInteraction.setRichTextDraft(page, analyticsContext: origin)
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
            case .empty:
                self.chatInteraction.setRichTextDraft(nil)
            }
        }
        // The inline editor changed → just re-propagate the input height. We deliberately DON'T sync the
        // stored draft here: that re-emits the draft signal → re-seeds the editor → loops (and churns media
        // ids, which is what made the image blue-box and the field read-only). The editor stays the source of
        // truth; the send path composes from it directly.
        container.richDraftHeightChanged = { [weak self] in
            self?.inputDidUpdateLayout(animated: true)
        }
        container.stagedFilesChanged = { [weak self] in
            guard let self else {
                return
            }
            let sendState = ChatInputView.sendButtonState(
                from: self.chatInteraction.presentation,
                hasRichDraft: self.chatInteraction.richTextDraft != nil || self.container.hasStagedFiles,
                canStopIncomingStreamingMessage: self.canStopIncomingStreamingMessage
            )
            self.updateSendButton(sendState, animated: true)
        }
        container.richDraftContentChanged = { [weak self] in
            self?.scheduleInlineRichDraftStore()
        }
        richDraftDisposable.set((chatInteraction.richTextDraftSignal |> deliverOnMainQueue).start(next: { [weak self] page in
            guard let self = self else { return }
            let shownPage = self.chatInteraction.presentation.textRestriction == nil ? page : nil
            if self.container.setRichDraft(shownPage, theme: self.currentChatTheme ?? theme) {
                self.inputDidUpdateLayout(animated: true)
            }
            let sendState = ChatInputView.sendButtonState(
                from: self.chatInteraction.presentation,
                hasRichDraft: shownPage != nil || self.container.hasStagedFiles,
                canStopIncomingStreamingMessage: self.canStopIncomingStreamingMessage
            )
            self.updateSendButton(sendState, animated: true)

            if page != nil { self.deletedRichDraft = nil }
            self.updateRichDraftKeyHandlers()
        }))
        chatInteraction.reloadRichTextDraft()
        self.bindIncomingTypingDraft(for: chatInteraction.chatLocation, animated: false)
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
        guard let preview = container.richDraftPreview, preview.isInlineEditing, let blocks = preview.currentOutgoing() else {
            return
        }
        if let page = richTextInstantPage(from: blocks, media: preview.currentMedia()) {
            chatInteraction.storeRichTextDraftSnapshot(page, threadId: threadId)
        }
    }

    private func bindIncomingTypingDraft(for chatLocation: ChatLocation, animated: Bool) {
        let key = PeerAndThreadId(peerId: chatLocation.peerId, threadId: chatLocation.threadId)
        guard self.incomingTypingDraftKey != key else {
            return
        }

        self.incomingTypingDraftKey = key
        self.updateCanStopIncomingStreamingMessage(false, animated: animated)

        let viewKey = PostboxViewKey.typingDrafts(key)
        var signal = self.chatInteraction.interactionContext.account.postbox.combinedView(keys: [viewKey])
        |> map { views -> Bool in
            guard let view = views.views[viewKey] as? TypingDraftsView, let typingDraft = view.typingDraft else {
                return false
            }
            return typingDraft.attributes.contains(where: { attribute in
                return (attribute as? TypingDraftMessageAttribute)?.canStop == true
            })
        }
        |> distinctUntilChanged
        |> deliverOnMainQueue

        if let contents = self.chatInteraction.mode.customChatContents {
            signal = (.single(contents.isAnswering) |> then(contents.kindUpdated |> deliverOnMainQueue |> map { contents.isAnswering }))
            |> distinctUntilChanged
            |> deliverOnMainQueue
        }

        self.incomingTypingDraftDisposable.set(signal.start(next: { [weak self] canStop in
            guard let self, self.incomingTypingDraftKey == key else {
                return
            }
            self.updateCanStopIncomingStreamingMessage(canStop, animated: true)
        }))
    }

    private func updateCanStopIncomingStreamingMessage(_ canStop: Bool, animated: Bool) {
        guard self.canStopIncomingStreamingMessage != canStop else {
            return
        }
        self.canStopIncomingStreamingMessage = canStop

        let sendState = ChatInputView.sendButtonState(
            from: self.chatInteraction.presentation,
            hasRichDraft: self.chatInteraction.richTextDraft != nil || self.container.hasStagedFiles,
            canStopIncomingStreamingMessage: canStop
        )
        self.updateSendButton(sendState, animated: animated)
    }

    private func updateSendButton(_ state: ChatInputSendModel.State, animated: Bool) {
        guard !isTranscribing else { return }
        let wasInField = container.isSendButtonInField
        let hadState = sendButton.hasAppliedState
        let desiredChanged = sendButton.update(state: state, animated: animated)
        let animated = animated && hadState && window != nil
        if wasInField != container.isSendButtonInField {
            container.springsFieldMerge = animated && container.isSendButtonInField && chatInteraction.presentation.state == .normal
            let needed = height(for: frame.width)
            if animated, let delegate, abs(needed - frame.height) > 0.5 {
                delegate.inputChanged(height: needed, animated: true)
            } else {
                container.updateLayout(transition: animated ? .animated(duration: ChatInputSendModel.fieldMotionDuration, curve: .easeOut) : .immediate)
            }
            container.springsFieldMerge = false
        } else if desiredChanged {
            container.updateLayout(transition: animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate)
        }
    }

    /// The just-deleted rich draft, kept so ⌘Z can restore it.
    private var deletedRichDraft: (page: InstantPage, origin: AnalyticsContext)?

    /// Window key handlers active only around a rich draft (the text field is hidden, so its own handlers
    /// can't fire). While a draft is shown: Enter sends it, Delete removes the whole draft. After a delete:
    /// ⌘Z restores it (while the composer is still empty). Re-evaluated whenever the draft state changes.
    private func updateRichDraftKeyHandlers() {
        let window = chatInteraction.interactionContext.window
        window.remove(object: self, for: .Return)
        window.remove(object: self, for: .Delete)
        window.remove(object: self, for: .Z, modifierFlags: [.command], forceCheckFlags: true)
        window.remove(object: self, for: .Z, modifierFlags: [.command, .shift], forceCheckFlags: true)

        guard chatInteraction.presentation.textRestriction == nil else {
            return
        }

        // Whether the draft is shown in the LIVE inline editor (vs the read-only preview). On macOS 12+ the
        // preview hosts every draft, media blocks included, in the inline editor. Both cases get a window Return
        // handler honoring the send preference; the inline case rejects non-send Returns so the editor adds a
        // newline, while Delete/⌘Z go to the editor.
        let isInlineEditable: Bool = {
            guard #available(macOS 12, *) else { return false }
            return chatInteraction.richTextDraft != nil
        }()

        if isInlineEditable {
            // Return follows the plain-input send preference even with the caret inside the editor: the
            // configured send combo (Enter, or ⌘/⇧-Enter) sends; any other Return combo is rejected so the
            // editor inserts a newline. A window handler (not just the editor's own Return) is needed so
            // ⌘-Enter — which the editor never receives as `insertNewline` — still sends.
            window.set(handler: { [weak self] event -> KeyHandlerResult in
                guard let self = self, self.chatInteraction.richTextDraft != nil else { return .rejected }
                let silentResult = self.processRichDraftSilentSendShortcut(event)
                if silentResult != .rejected {
                    return silentResult
                }
                if FastSettings.checkSendingAbility(for: event) {
                    self.chatInteraction.sendMessage(false, nil, self.chatInteraction.presentation.messageEffect)
                    return .invoked
                }
                return .rejected
            }, with: self, for: .Return, priority: .high, modifierFlags: nil)
            // ⌘Z / ⌘⇧Z drive the editor's undo / redo.
            window.set(handler: { [weak self] _ -> KeyHandlerResult in
                self?.container.richDraftPreview?.undoInline()
                return .invoked
            }, with: self, for: .Z, priority: .high, modifierFlags: [.command])
            window.set(handler: { [weak self] _ -> KeyHandlerResult in
                self?.container.richDraftPreview?.redoInline()
                return .invoked
            }, with: self, for: .Z, priority: .high, modifierFlags: [.command, .shift])
        } else if chatInteraction.richTextDraft != nil {
            // Enter sends (honoring the Enter / ⌘-Enter send preference).
            window.set(handler: { [weak self] event -> KeyHandlerResult in
                guard let self = self, self.chatInteraction.richTextDraft != nil else { return .rejected }
                let silentResult = self.processRichDraftSilentSendShortcut(event)
                if silentResult != .rejected {
                    return silentResult
                }
                if FastSettings.checkSendingAbility(for: event) {
                    self.chatInteraction.sendMessage(false, nil, self.chatInteraction.presentation.messageEffect)
                    return .invoked
                }
                return .rejected
            }, with: self, for: .Return, priority: .high, modifierFlags: nil)

            // Delete removes the whole draft, stashing it for ⌘Z.
            window.set(handler: { [weak self] _ -> KeyHandlerResult in
                guard let self = self, let draft = self.chatInteraction.richTextDraft else { return .rejected }
                self.deletedRichDraft = (draft, self.chatInteraction.captureAnalyticsContext())
                self.chatInteraction.setRichTextDraft(nil)
                return .invoked
            }, with: self, for: .Delete, priority: .high, modifierFlags: nil)
        } else if deletedRichDraft != nil {
            // ⌘Z restores the just-deleted draft, but only while the composer is still empty (otherwise let
            // the normal text undo run).
            window.set(handler: { [weak self] _ -> KeyHandlerResult in
                guard let self = self, let draft = self.deletedRichDraft,
                      self.chatInteraction.presentation.effectiveInput.inputText.isEmpty else { return .rejected }
                self.deletedRichDraft = nil
                self.chatInteraction.setRichTextDraft(draft.page, analyticsContext: draft.origin)
                return .invoked
            }, with: self, for: .Z, priority: .high, modifierFlags: [.command])
        }
    }
    
    private func textLock(_ state: ChatPresentationInterfaceState) -> ChatInputTextLock? {
        guard let restriction = state.textRestriction else {
            return nil
        }
        return ChatInputTextLock(
            restriction: restriction,
            boosts: state.textRestrictionBoosts,
            allowed: state.allowedSendingKinds,
            color: ChatInputStateLoomContent.color((currentChatTheme ?? theme).colors.darkGrayText)
        )
    }

    public func set(_ state: Updated_ChatTextInputState) {
        guard chatInteraction.presentation.textRestriction == nil else {
            return
        }
        self.chatInteraction.update({
            $0.withUpdatedEffectiveInputState(state.textInputState())
        })
    }
    
    private func processRichDraftSilentSendShortcut(_ event: NSEvent) -> KeyHandlerResult {
        guard ChatSilentSendShortcut.matches(event) else { return .rejected }
        let window = chatInteraction.interactionContext.window
        if let input = window.firstResponder as? NSTextInputClient, input.hasMarkedText() { return .invokeNext }
        guard let responder = window.firstResponder as? NSView, responder.isDescendant(of: self) else { return .invokeNext }
        if !event.isARepeat, ChatSilentSendShortcut.isAvailable(for: chatInteraction) {
            chatInteraction.sendMessage(true, nil, chatInteraction.presentation.messageEffect)
        }
        return .invoked
    }

    private var markNextTextChangeToFalseActivity: Bool = false
    private var animatesInputLayout = true

    public func textViewEnterPressed(_ event: NSEvent) -> Bool {
        
        let interaction = self.chatInteraction
        let context = interaction.interactionContext
        let silent = ChatSilentSendShortcut.matches(event)
        if silent, textView.inputView.hasMarkedText() { return false }
        if silent && (event.isARepeat || !ChatSilentSendShortcut.isAvailable(for: interaction)) { return true }
        if silent || FastSettings.checkSendingAbility(for: event) {
            if let transcription = interaction.voiceTranscription, transcription.isActive {
                transcription.perform(.edit)
                return true
            }
            let text = textView.string().trimmed
            if text.length > interaction.maxInputCharacters {
                if context.isPremium || context.premiumIsBlocked {
                    alert(for: context.window, info: L.chat.inputErrorMessageTooLong(text.length - Int(interaction.maxInputCharacters)))
                } else {
                    verifyAlert_button(for: context.window, information: L.chat.inputErrorMessageTooLong(text.length - Int(interaction.maxInputCharacters)), ok: L.alert.ok, cancel: "", option: L.premium.getPremiumDouble, successHandler: { result in
                        switch result {
                        case .thrid:
                            AppActions.perform(.featureShowPremiumLimit, context, (.caption(text.length), nil))
                        default:
                            break
                        }

                    })
                }
                return true
            }
            if !text.isEmpty || !interaction.presentation.interfaceState.forwardMessageIds.isEmpty || interaction.presentation.state == .editing || container.hasStagedFiles {
                interaction.sendMessage(silent, nil, interaction.presentation.messageEffect)
                if interaction.peerIsAccountPeer {
                    interaction.interactionContext.account.updateLocalInputActivity(peerId: interaction.activitySpace, activity: .typingText, isPresent: false)
                }
                markNextTextChangeToFalseActivity = true
            } else if text.isEmpty {
                interaction.scrollToLatest(true)
            }
            return true
        }
        return false
    }
    
    static let inputSideInset: CGFloat = 12
    public static let inputBottomInset: CGFloat = 12

    var onGeometryChange: (() -> Void)?

    var historyMessageGap: CGFloat {
        composer?.messageGap ?? ChatHistoryBottomRowItem.messageInputGap
    }

    var composerField: NSRect? {
        let field = container.textFieldContainer
        guard !container.isHidden, !container.fieldHidden, field.superview != nil, !field.bounds.isEmpty else { return nil }
        return field.convert(field.bounds, to: self)
    }

    public func height(for width: CGFloat) -> CGFloat {
        let contentHeight:CGFloat = contentHeight(for: width)
        var sumHeight = contentHeight + (composer?.inputBottomInset ?? Self.inputBottomInset)
        if let markupSize = replyMarkupSize {
            bottomHeight = min(
                ChatInputView.maxBottomHeight,
                markupSize.height + 6
            ) + ChatInputView.keyboardGlassBottomMargin
        } else {
            bottomHeight = 0
        }
        if chatInteraction.presentation.isKeyboardShown {
            sumHeight += bottomHeight
        }
        return sumHeight
    }
    
    
    
    
    public override var responder:NSResponder? {
        // While a text-only rich draft is shown inline, the composer's focus target is the live editor (the
        // plain text field is hidden) — so typing / deleting edits the draft in place.
        if let editor = container.richDraftPreview?.editorResponder {
            return editor
        }
        return textView.inputView
    }
    
    public func updateInterface(with interaction:ChatInteraction) -> Void {
        if let document {
            document.batch { applyInterface(interaction) }
        } else {
            applyInterface(interaction)
        }
    }

    private func applyInterface(_ interaction: ChatInteraction) {
        self.chatInteraction = interaction
        sendButton.prepare(with: chatInteraction)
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
        ready.set(accessory.nodeReady.get() |> map {_ in return true} |> take(1) )
        

        
        updateLayout(size: frame.size, transition: .immediate)
        
        self.updateInput(interaction.presentation, prevState: ChatPresentationInterfaceState(chatLocation: interaction.chatLocation, chatMode: interaction.mode), animated: false, initial: true)

    }
    
    private var textPlaceholder: String {
        
        
        if let amount = chatInteraction.presentation.sendPaidMessageStars {
            return L.message.placeholderPaidMessage(L.star.listItemCount(Int(amount.value)))
        }
        
        if case let .thread(mode) = chatInteraction.mode {
            switch mode {
            case .comments:
                return L.messages.placeholderComment
            case .replies:
                return L.messages.placeholderReply
            case .topic:
                return L.messages.placeholderSentMessage
            case .savedMessages, .saved: 
                break
            }
        }
        if case let .customChatContents(contents) = chatInteraction.mode {
            switch contents.kind {
            case .awayMessageInput:
                return L.chatInput.businessAway
            case .greetingMessageInput:
                return L.chatInput.businessGreeting
            case .quickReplyMessageInput:
                return L.chatInput.businessQuickReply
            case .welcomeMessages:
                if let limit = contents.messageLimit,
                   let historyCount = chatInteraction.presentation.historyCount,
                   historyCount >= limit {
                    return L.welcomeMessage.limitReached(limit)
                }
                return L.welcomeMessage.inputPlaceholder
            case .searchHashtag:
                return ""
            case .htmlDemo:
                return L.messages.placeholderSentMessage
            case .aiAssistant:
                if let reason = contents.inputLockedReason {
                    return reason
                }
                return contents.inputPlaceholder ?? L.chat.inputViewMessageAIAssistant
            }
        }
        if case .customLink = chatInteraction.mode {
            return L.chatInput.businessLink
        }
        
        guard let peer = chatInteraction.presentation.peer else {
            return L.messages.placeholderSentMessage
        }
        
        if chatInteraction.presentation.textRestriction != nil, chatInteraction.presentation.state == .normal {
            return document != nil ? "" : L.channel.persmissionMessageBlock
        }
        

            
        if let cachedData = chatInteraction.presentation.cachedData as? CachedChannelData {
            let viewForumAsMessages = cachedData.viewForumAsMessages.knownValue
            if TelegramUtilsHooks.shared.peerIsForum(peer), viewForumAsMessages == true {
                if let replyMessage = chatInteraction.presentation.interfaceState.replyMessage {
                    if let threadInfo = replyMessage.associatedThreadInfo {
                        return L.message.placeholderReplyToTopic(threadInfo.title)
                    }
                } else {
                    return L.message.placeholderMessageInGeneral
                }
            }
        }

        if let user = peer as? TelegramUser, let botInfo = user.botInfo, botInfo.flags.contains(.hasForum), !botInfo.flags.contains(.forumManagedByUser) {
            if chatInteraction.chatLocation.threadId == nil {
                return L.chat.offThreadMessage
            }
        }

        if chatInteraction.presentation.interfaceState.editState != nil {
            return L.message.placeholderEdit
        }
        if chatInteraction.mode == .scheduled {
            return L.messages.placeholderScheduled
        }
        if let replyMarkup = chatInteraction.presentation.keyboardButtonsMessage?.replyMarkup {
            if let placeholder = replyMarkup.placeholder {
                return placeholder
            }
        }
        if let peer = chatInteraction.presentation.peer {
            if let peer = peer as? TelegramChannel {
                if peer.hasPermission(.canBeAnonymous) {
                    return L.messages.placeholderAnonymous
                }
            }
            if peer.isChannel {
                return FastSettings.isChannelMessagesMuted(peer.id) ? L.messages.placeholderSilentBroadcast : L.messages.placeholderBroadcast
            }
        }
        if !chatInteraction.peerIsAccountPeer {
            return L.messages.placeholderAnonymous
        }
        return L.messages.placeholderSentMessage
    }
    
    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        let theme = (theme as! TelegramPresentationTheme)
        self.currentChatTheme = theme
        if shownTextLock != nil, let lock = textLock(chatInteraction.presentation) {
            shownTextLock = lock
            document?.setDisallow(lock)
        }
        document?.scheduleSync()

        recordingPanel?.updateLocalizationAndTheme(theme: theme)
        container.updateExpandImage(theme)

        // Forward the appearance change to each ghost — its forceAppearance
        // didSet rebuilds the inner NSGlassEffectView at the new dark/light
        // boundary (Apple's glass surface bakes its render appearance at
        // construction time, so toggling .appearance on the existing instance
        // leaves it visually stale). Without this, the merged SDF surface
        // keeps the previous theme's tint until something else triggers a
        // ghost rebuild (resize, reparent, etc.).
        attachGhost?.updateLocalizationAndTheme(theme: theme)
        container.textGhost?.updateLocalizationAndTheme(theme: theme)
        voiceGhost?.updateLocalizationAndTheme(theme: theme)
        botMenuGhost?.updateLocalizationAndTheme(theme: theme)
        keyboardGhost?.updateLocalizationAndTheme(theme: theme)

        // Install the chat-theme tint on every ghost. Without this each
        // ghost's `applyAppearance` falls back to
        // `presentation.colors.background` (the app theme singleton), which
        // is wrong for chats on a custom palette / wallpaper — the input
        // bar would tint with the app background instead of the chat's.
        let chatGlassTint = theme.colors.background.withAlphaComponent(0.4)
        attachGhost?.customTint = chatGlassTint
        container.textGhost?.customTint = chatGlassTint
        voiceGhost?.customTint = chatGlassTint
        botMenuGhost?.customTint = chatGlassTint
        keyboardGhost?.customTint = chatGlassTint
        container.rootGlass?.update(chatTheme: theme)

       
        stateView?.updateLocalizationAndTheme(theme: theme)
        stateProvider?.updateLocalizationAndTheme(theme: theme)
        selectionProvider?.updateLocalizationAndTheme(theme: theme)
        composer?.updateLocalizationAndTheme(theme: theme)
        // When the user is in selection mode, the action panel is presented
        // in place of the regular input row — forward the chat theme so it
        // resolves tints/colours through the chat palette instead of the
        // global app theme.
        messageActionsPanelView?.updateLocalizationAndTheme(theme: theme)
        self.needUpdateReplyMarkup(with: chatInteraction.presentation, false)
    
        accessory.update(with: chatInteraction.presentation, context: chatInteraction.interactionContext, animated: false)
        
        
        let myPeerColor = chatInteraction.interactionContext.myPeer?.namePeerColor
        let colors: PeerNameColors.Colors
        if let myPeerColor = myPeerColor {
            colors = chatInteraction.interactionContext.peerNameColors.get(myPeerColor)
        } else {
            colors = .init(main: theme.colors.accent)
        }
        textView.inputTheme = theme.inputTheme
            .withUpdatedQuote(colors)
            .withUpdatedPlaceholderColor(theme.colors.darkGrayText)
    }
    
    private func presentationDidChange(_ value: ChatPresentationInterfaceState, previous oldValue: ChatPresentationInterfaceState, animated: Bool) {
        if let document {
            document.batch { applyPresentationUpdate(value, oldValue: oldValue, animated: animated) }
        } else {
            applyPresentationUpdate(value, oldValue: oldValue, animated: animated)
        }
    }

    private func applyPresentationUpdate(_ value: ChatPresentationInterfaceState, oldValue: ChatPresentationInterfaceState, animated: Bool) {
        if let composer {
            composer.actions.applyPresentation(value, oldValue: oldValue, animated: animated)
        }
        if value.chatLocation != oldValue.chatLocation {
            self.bindIncomingTypingDraft(for: value.chatLocation, animated: animated)
            if value.chatLocation.peerId != oldValue.chatLocation.peerId || value.chatLocation.threadId != oldValue.chatLocation.threadId {
                if self.hasPendingInlineRichDraftStore {
                    self.storeInlineRichDraft(threadId: oldValue.chatLocation.threadId)
                }
                self.cancelInlineRichDraftStore()
                self.container.richDraftPreview?.reseedEditorOnNextUpdate()
                self.deletedRichDraft = nil
                self.chatInteraction.reloadRichTextDraft()
                self.chatInteraction.loadPersistentRichTextDraft()
            }
        }
        let sendState = ChatInputView.sendButtonState(
            from: value,
            hasRichDraft: chatInteraction.richTextDraft != nil || container.hasStagedFiles,
            canStopIncomingStreamingMessage: self.canStopIncomingStreamingMessage
        )
        self.updateSendButton(sendState, animated: animated)

        let textPermissionChanged = value.textRestriction != oldValue.textRestriction
            || value.textRestrictionBoosts != oldValue.textRestrictionBoosts
            || (value.textRestriction != nil && value.allowedSendingKinds != oldValue.allowedSendingKinds)

        if textPermissionChanged {
            if value.textRestriction != nil, container.richDraftPreview != nil {
                cancelInlineRichDraftStore()
                storeInlineRichDraft(threadId: value.chatLocation.threadId)
            }
            if container.setRichDraft(value.textRestriction == nil ? chatInteraction.richTextDraft : nil, theme: currentChatTheme ?? theme) {
                inputDidUpdateLayout(animated: animated)
            }
            updateRichDraftKeyHandlers()
        }

        if value.effectiveInput != oldValue.effectiveInput || oldValue.state != value.state || textPermissionChanged {
            applyInput(value, prevState: oldValue, animated: animated, updatesLoomActions: false)
        }
        if pluginAccessory != nil || ChatPluginHooks.inputAccessory != nil,
           value.effectiveInput.inputText != oldValue.effectiveInput.inputText || value.state != oldValue.state
            || value.chatLocation != oldValue.chatLocation || textPermissionChanged {
            refreshPluginAccessory()
        }
        if value.sendPaidMessageStars != oldValue.sendPaidMessageStars {
            updatePlaceholder()
        }

        updateAttachments(value,animated)

        var urlPreviewChanged:Bool
        if value.urlPreview?.0 != oldValue.urlPreview?.0 {
            urlPreviewChanged = true
        } else if let valuePreview = value.urlPreview?.1, let oldValuePreview = oldValue.urlPreview?.1 {
            urlPreviewChanged = !valuePreview.isEqual(to: oldValuePreview)
        } else if (value.urlPreview?.1 == nil) != (oldValue.urlPreview?.1 == nil) {
            urlPreviewChanged = true
        } else {
            urlPreviewChanged = false
        }

        urlPreviewChanged = urlPreviewChanged || value.interfaceState.effectiveComposeDisableUrlPreview != oldValue.interfaceState.effectiveComposeDisableUrlPreview

        let peerIsNotEqual = value.peer.flatMap(EnginePeer.init) != oldValue.peer.flatMap(EnginePeer.init)

        if !isEqualMessageList(lhs: value.interfaceState.forwardMessages, rhs: oldValue.interfaceState.forwardMessages) || value.interfaceState.forwardMessageIds != oldValue.interfaceState.forwardMessageIds || value.interfaceState.replyMessageId != oldValue.interfaceState.replyMessageId || value.interfaceState.editState != oldValue.interfaceState.editState || urlPreviewChanged || value.interfaceState.hideSendersName != oldValue.interfaceState.hideSendersName || value.interfaceState.hideCaptions != oldValue.interfaceState.hideCaptions || value.interfaceState.linkBelowMessage != oldValue.interfaceState.linkBelowMessage || value.interfaceState.largeMedia != oldValue.interfaceState.largeMedia || peerIsNotEqual || value.interfaceState.suggestPost != oldValue.interfaceState.suggestPost {
            updateAdditions(value,animated)
        }

        if value.state != oldValue.state || textPermissionChanged {
            needUpdateChatState(with:value.state, animated)
        }

        var updateReplyMarkup = false

        if let lhsMessage = value.keyboardButtonsMessage, let rhsMessage = oldValue.keyboardButtonsMessage {
            if lhsMessage.id != rhsMessage.id || lhsMessage.stableVersion != rhsMessage.stableVersion {
                updateReplyMarkup = true
            }
        } else if (value.keyboardButtonsMessage == nil) != (oldValue.keyboardButtonsMessage == nil) {
            updateReplyMarkup = true
        }

        if !updateReplyMarkup {
            updateReplyMarkup = value.isKeyboardShown != oldValue.isKeyboardShown
        }

        if updateReplyMarkup {
            needUpdateReplyMarkup(with: value, animated, previous: oldValue)
            inputDidUpdateLayout(animated: animated)
        }

        let effectChatChanged = value.chatLocation.peerId != oldValue.chatLocation.peerId || value.chatLocation.threadId != oldValue.chatLocation.threadId
        if effectChatChanged {
            updateMessageEffect(nil, animated: false)
        }
        if effectChatChanged || value.interfaceState.messageEffect != oldValue.interfaceState.messageEffect {
            self.updateMessageEffect(value.interfaceState.messageEffect, animated: animated)
        }
        self.messageEffect?.change(opacity: value.effectiveInput.inputText.isEmpty || value.interfaceState.editState != nil ? 0 : 1, animated: animated)
    }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        if window != nil, window !== newWindow {
            cancelMessageEffectPreview()
            messageEffect?.isHidden = false
        }
        super.viewWillMove(toWindow: newWindow)
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        document?.viewportChanged()
        recordingPanel?.setWindow(window as? Window)
        refreshPluginAccessory()
    }

    func refreshPluginAccessory() {
        guard pluginAccessory != nil || ChatPluginHooks.inputAccessory != nil else { return }
        let state = chatInteraction.presentation
        let peer = chatInteraction.peerId
        let input = state.effectiveInput.inputText.utf8.prefix(257)
        let prefix: String?
        if window != nil, chatInteraction.mode == .history, state.state == .normal,
           chatInteraction.chatLocation.threadId == nil,
           permissionText(from: state.peer, for: .banSendText, cachedData: state.cachedData) == nil,
           input.first == 47, input.count <= 256,
           input.dropFirst().allSatisfy({ (48...57).contains($0) || (65...90).contains($0) ||
               (97...122).contains($0) || $0 == 45 || $0 == 95 }) {
            prefix = String(decoding: input, as: UTF8.self)
        } else {
            prefix = nil
        }

        if let prefix, pluginAccessoryPeer == peer, let pluginAccessory,
           ChatPluginHooks.inputAccessory != nil, pluginAccessory.isActive() {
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
            container.pluginAccessoryView = pluginAccessory?.view
            if window != nil { inputDidUpdateLayout(animated: false) }
        }
    }

    private func placeMessageEffectBadge(width: CGFloat) {
        guard let badge = messageEffect else { return }
        let frame = InputMessageEffectView.badgeFrame(size: badge.bounds.size, composerWidth: width)
        if badge.frame != frame {
            badge.frame = frame
        }
    }

    private func cancelMessageEffectPreview() {
        messageEffectPreviewGeneration = UUID()
        messageEffectArtworkDisposable.set(nil)
        messageEffectPlayer?.removeFromSuperview()
        messageEffectPlayer = nil
        messageEffectFlight?.removeFromSuperview()
        messageEffectFlight = nil
    }

    private func isCurrentMessageEffectPreview(_ request: MessageEffectPreviewRequest) -> Bool {
        let state = chatInteraction.presentation
        return request.matches(generation: messageEffectPreviewGeneration, badge: messageEffect, window: window, chatLocation: state.chatLocation)
            && messageEffect?.window === window && state.interfaceState.messageEffect?.effect == selectedMessageEffect
    }

    private func updateMessageEffect(_ messageEffect: ChatInterfaceMessageEffect?, animated: Bool) {
        guard selectedMessageEffect != messageEffect?.effect else { return }
        cancelMessageEffectPreview()
        selectedMessageEffect = messageEffect?.effect
        if let outgoing = self.messageEffect {
            self.messageEffect = nil
            outgoing.userInteractionEnabled = false
            performSubviewRemoval(outgoing, animated: animated)
        }
        guard let messageEffect else { return }
        let interaction = chatInteraction
        let context = interaction.interactionContext
        let file = messageEffect.effect.effectSticker._parse()
        let badge = InputMessageEffectView(account: context.account, file: file, size: NSMakeSize(16, 16))
        badge.userInteractionEnabled = true

        let showMenu: (Control) -> Void = { [weak self, weak interaction] control in
            guard let self, self.messageEffect === control, let interaction, self.chatInteraction === interaction,
                  let event = Control.currentInteractionEvent else { return }
            let sendMenu = interaction.sendMessageMenu(true) |> deliverOnMainQueue
            _ = sendMenu.startStandalone(next: { [weak self, weak interaction, weak control] menu in
                guard let self, let control, self.messageEffect === control, let interaction, self.chatInteraction === interaction,
                      let menu else { return }
                interaction.showInputMenu(menu, event: event, for: control)
            })
        }
        badge.set(handler: showMenu, for: .Down)
        badge.set(handler: showMenu, for: .LongMouseDown)

        self.messageEffect = badge
        let state = interaction.presentation
        badge.change(opacity: state.effectiveInput.inputText.isEmpty || state.interfaceState.editState != nil ? 0 : 1, animated: false)
        addSubview(badge)
        placeMessageEffectBadge(width: bounds.width)

        guard let fromRect = messageEffect.fromRect, let window = badge.window as? Window else { return }
        let request = MessageEffectPreviewRequest(generation: messageEffectPreviewGeneration, badge: badge, window: window, chatLocation: state.chatLocation)
        let layer = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext,
                                           emoji: .init(fileId: file.fileId.id, file: file, emoji: ""), size: badge.frame.size)
        let toRect = badge.convert(badge.bounds, to: nil)
        badge.isHidden = true
        messageEffectFlight = parabollicReactionAnimation(
            layer, fromPoint: NSPoint(x: fromRect.midX, y: fromRect.midY),
            toPoint: NSPoint(x: toRect.midX, y: toRect.midY), window: window, completion: { [weak self, weak badge] _ in
            DispatchQueue.main.async { [weak self, weak badge] in
                guard self?.isCurrentMessageEffectPreview(request) == true else { return }
                NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .default)
                badge?.isHidden = false
            }
        })

        DispatchQueue.main.async { [weak self, weak interaction] in
            guard let self, self.isCurrentMessageEffectPreview(request), let interaction,
                  interaction.presentation.interfaceState.messageEffect?.fromRect == fromRect else { return }
            interaction.update {
                $0.updatedInterfaceState { $0.withRemovedEffectRect() }
            }
        }

        let animationFile = messageEffect.effect.effectAnimation?._parse()
        guard let resource = animationFile?.resource ?? file.premiumEffect?.resource else { return }
        let animationId = (animationFile ?? file).fileId.id
        let size = NSSize(width: 200, height: 200)
        let artwork = context.account.postbox.mediaBox.resourceData(resource)
        |> filter { $0.complete }
        |> take(1)
        |> map { data -> LottieAnimation? in
            data.read().map {
                LottieAnimation(compressed: $0, key: .init(key: .bundle("_prem_effect_\(animationId)"), size: size, backingScale: Int(System.backingScale), mirror: false),
                                cachePurpose: .temporaryLZ4(.effect), playPolicy: .onceEnd)
            }
        }
        |> deliverOnMainQueue
        messageEffectArtworkDisposable.set(artwork.start(next: { [weak self, weak badge, weak window] animation in
            guard let self, let badge, let content = window?.contentView, let animation,
                  self.isCurrentMessageEffectPreview(request) else { return }
            self.placeMessageEffectBadge(width: self.bounds.width)
            let anchor = content.convert(badge.bounds, from: badge)
            let frame = NSRect(x: anchor.minX - size.width / 2 - 50, y: anchor.minY - size.height / 2 + 30,
                               width: size.width, height: size.height)
            let player = MessageEffectArtworkView(frame: frame)
            self.messageEffectPlayer = player
            content.addSubview(player)
            player.play(animation) { [weak self, weak player] in
                guard let self, let player, self.messageEffectPlayer === player else { return }
                self.messageEffectPlayer = nil
            }
        }))
    }

    public func needUpdateReplyMarkup(with state:ChatPresentationInterfaceState, _ animated:Bool, previous: ChatPresentationInterfaceState? = nil) {
        guard let keyboardMessage = state.keyboardButtonsMessage, let attribute = keyboardMessage.replyMarkup, state.isKeyboardShown || attribute.flags.contains(.persistent) else {
            return
        }
        if let composer, let document {
            updateDocumentReplyMarkup(keyboardMessage: keyboardMessage, attribute: attribute, state: state, animated: animated, previous: previous, composer: composer, document: document)
            return
        }
        guard let bottomView = container.markupScroll, let documentView = bottomView.documentView else {
            return
        }
        let replacesVisible = previous.map {
            ChatInputReplyMarkupTransition.replacesVisibleKeyboard(
                wasShown: $0.isKeyboardShown,
                isShown: state.isKeyboardShown,
                previous: $0.keyboardButtonsMessage?.replyMarkup?.rows,
                next: attribute.rows
            )
        } ?? false
        let crossFades = animated && window != nil && replacesVisible
        let content: ReplyMarkupContainerView
        if let current = replyMarkupContent, !crossFades {
            content = current
        } else {
            content = ReplyMarkupContainerView(frame: .zero)
            content.background = .clear
            if let current = replyMarkupContent {
                performSubviewRemoval(current, animated: crossFades, duration: ChatInputReplyMarkupTransition.duration, completed: { [weak self, weak current] _ in
                    current?.removeFromSuperview()
                    self?.updateReplyMarkupDocumentSize()
                })
            }
            documentView.addSubview(content)
            replyMarkupContent = content
            if crossFades {
                content.layer?.animateAlpha(from: 0, to: 1, duration: ChatInputReplyMarkupTransition.duration)
            }
        }
        let width = ChatInputView.replyMarkupWidth(for: frame.width)
        let interactions = chatInteraction.processBotKeyboard(with: keyboardMessage)
        let revision = ChatInputKeyboardLoomHost.revision(for: keyboardMessage)
        if let (host, created) = replyMarkupLoomHost(in: content, rows: attribute.rows, interactions: interactions, revision: revision, theme: theme, width: width) {
            if !created {
                host.update(rows: attribute.rows, interactions: interactions, revision: revision, theme: theme, width: width)
            }
            content.frame = NSMakeRect(0, 0, width, host.height)
            replyMarkupModel = nil
            updateReplyMarkupDocumentSize()
            bottomView.contentView.scroll(to: NSZeroPoint)
            return
        }
        let markup = ReplyMarkupNode(attribute.rows, attribute.flags, interactions, theme, content, true, outerCornerRadius: 16)
        markup.measureSize(width)
        markup.redraw()
        markup.layout()
        content.frame = NSMakeRect(0, 0, markup.size.width, markup.size.height)
        replyMarkupModel = markup
        updateReplyMarkupDocumentSize()
        bottomView.contentView.scroll(to: NSZeroPoint)
    }

    private func updateDocumentReplyMarkup(keyboardMessage: Message, attribute: ReplyMarkupMessageAttribute, state: ChatPresentationInterfaceState, animated: Bool, previous: ChatPresentationInterfaceState?, composer: ChatInputDocumentComposer, document: ChatInputDocumentHost) {
        let replacesVisible = previous.map {
            ChatInputReplyMarkupTransition.replacesVisibleKeyboard(
                wasShown: $0.isKeyboardShown,
                isShown: state.isKeyboardShown,
                previous: $0.keyboardButtonsMessage?.replyMarkup?.rows,
                next: attribute.rows
            )
        } ?? false
        let crossFades = animated && window != nil && replacesVisible
        let width = ChatInputView.replyMarkupWidth(for: frame.width)
        let interactions = chatInteraction.processBotKeyboard(with: keyboardMessage)
        let revision = ChatInputKeyboardLoomHost.revision(for: keyboardMessage)
        if let host = replyMarkupLoom, host.screen.isAttached, !crossFades {
            host.update(rows: attribute.rows, interactions: interactions, revision: revision, theme: theme, width: width)
            composer.keyboardHeight = host.height
            if let presenter = host.screen.presenter, let scroll = presenter.view.element(id: presenter.prefix + "scroll") {
                presenter.view.scroll(scroll, toOffset: 0, animated: false)
            }
            return
        }
        guard let host = ChatInputKeyboardLoomHost(context: chatInteraction.context, rows: attribute.rows, interactions: interactions, revision: revision, theme: theme, width: width, scale: window?.backingScaleFactor ?? System.backingScale) else {
            return
        }
        if let current = replyMarkupLoom {
            current.screen.detach(fade: crossFades ? ChatInputReplyMarkupTransition.duration : 0)
        }
        host.screen.attach(to: document, role: "keyboard", animated: crossFades)
        replyMarkupLoom = host
        replyMarkupModel = nil
        composer.keyboardHeight = host.height
    }

    private func updateReplyMarkupDocumentSize() {
        guard let documentView = container.markupScroll?.documentView, let size = replyMarkupSize else {
            return
        }
        let height = documentView.subviews.reduce(size.height) { max($0, $1.frame.maxY) }
        documentView.setFrameSize(NSMakeSize(size.width, height))
    }

    private var replyMarkupSize: NSSize? {
        if let markup = replyMarkupModel {
            return markup.size
        }
        if let host = replyMarkupLoom, host.screen.isAttached {
            return NSMakeSize(ChatInputView.replyMarkupWidth(for: frame.width), host.height)
        }
        if let host = replyMarkupLoom, host.view.superview != nil {
            return host.view.frame.size
        }
        return nil
    }

    private func replyMarkupLoomHost(in content: ReplyMarkupContainerView, rows: [ReplyMarkupRow], interactions: ReplyMarkupInteractions, revision: String, theme: TelegramPresentationTheme, width: CGFloat) -> (ChatInputKeyboardLoomHost, Bool)? {
        if let host = replyMarkupLoom, host.view.superview === content {
            return (host, false)
        }
        guard let host = ChatInputKeyboardLoomHost(context: chatInteraction.context, rows: rows, interactions: interactions, revision: revision, theme: theme, width: width, scale: window?.backingScaleFactor ?? System.backingScale) else {
            return nil
        }
        content.subviews.forEach { $0.removeFromSuperview() }
        content.addSubview(host.view)
        replyMarkupLoom = host
        return (host, true)
    }

    static func replyMarkupWidth(for width: CGFloat) -> CGFloat {
        return max(0, width - 26 - 3 * 2)
    }
    
    public var chatState: ChatState { setupState(container.chatState) }

    private var customSetupPanel: ChatCustomSetupPanel?

    private func setupState(_ state: ChatState) -> ChatState {
        guard let panel = customSetupPanel else {
            return state
        }
        switch state {
        case .normal, .editing:
            return .setup(panel)
        default:
            return state
        }
    }

    public func setCustomSetupPanel(_ panel: ChatCustomSetupPanel?, animated: Bool) {
        guard customSetupPanel != panel else {
            return
        }
        let wasShown = customSetupPanel != nil
        customSetupPanel = panel
        if panel != nil, !wasShown, window?.firstResponder === textView.inputView {
            window?.makeFirstResponder(nil)
        }
        needUpdateChatState(with: chatInteraction.presentation.state, animated)
    }

    public func contentHeight(for width: CGFloat) -> CGFloat {
        return container.contentHeight(for: width)
    }
    
    private var canMorphGlass: Bool {
        if let rootGlass = container.rootGlass {
            return window != nil && rootGlass.mergesGlass
        }
        return window != nil && !(container.inputRowGlassContainer is LegacyGlassEffectContainerView)
    }

    private struct GlassMorphPanel {
        let slots: (Bool) -> ChatInputGlassSlots?
        let setHidden: (Bool) -> Void
    }

    private func legacyMorphPanel(_ view: ChatInputGlassMorphing) -> GlassMorphPanel {
        GlassMorphPanel(slots: { [weak self, weak view] visible in
            guard let self, let view else { return nil }
            return self.container.glassSlots(of: view, visible: visible)
        }, setHidden: { [weak view] hidden in
            view?.setMorphGlassHidden(hidden)
        })
    }

    private func documentMorphSlots(_ slots: ChatInputGlassSlots?) -> ChatInputGlassSlots? {
        guard let slots else { return nil }
        let height = bounds.height
        return ChatInputGlassSlots(
            attach: slots.attach.map { ChatInputDocumentLayout.container($0, height: height) },
            text: ChatInputDocumentLayout.container(slots.text, height: height),
            voice: slots.voice.map { ChatInputDocumentLayout.container($0, height: height) }
        )
    }

    private var glassMorphPanel: GlassMorphPanel? {
        if let panel = recordingPanel {
            return GlassMorphPanel(slots: { [weak self, weak panel] visible in
                guard let self, let panel, let frame = self.recordingFrame, let slots = panel.glassMorphSlots(visible: visible) else { return nil }
                func local(_ rect: NSRect) -> NSRect {
                    NSRect(x: frame.minX + rect.minX, y: frame.maxY - rect.maxY, width: rect.width, height: rect.height)
                }
                return ChatInputGlassSlots(
                    attach: slots.attach.map(local),
                    text: local(slots.text),
                    voice: slots.voice.map(local)
                )
            }, setHidden: { [weak self, weak panel] hidden in
                panel?.setMorphGlassHidden(hidden)
                self?.document?.scheduleSync()
            })
        }
        if let view = recordingPanelView {
            return legacyMorphPanel(view)
        }
        if let provider = selectionProvider {
            return GlassMorphPanel(slots: { [weak self, weak provider] visible in
                self?.documentMorphSlots(provider?.glassMorphSlots(visible: visible))
            }, setHidden: { [weak provider] hidden in
                provider?.setMorphGlassHidden(hidden)
            })
        }
        if let view = messageActionsPanelView {
            return legacyMorphPanel(view)
        }
        if let provider = stateProvider, provider.content != nil {
            return GlassMorphPanel(slots: { [weak self, weak provider] visible in
                self?.documentMorphSlots(provider?.glassMorphSlots(visible: visible))
            }, setHidden: { [weak provider] hidden in
                provider?.setMorphGlassHidden(hidden)
            })
        }
        guard let view = stateView else { return nil }
        return legacyMorphPanel(view)
    }

    private func morphGlassIn(from slots: ChatInputGlassSlots) {
        container.isHidden = false
        container.startGlass(at: slots)
        container.morphFadeIn(duration: ChatInputView.glassMorphFadeIn)
    }

    private func morphGlassOut(into panel: GlassMorphPanel?, from slots: ChatInputGlassSlots) {
        guard let panel, panel.slots(false) != nil else {
            container.contentHidden = true
            container.isHidden = true
            return
        }
        glassMorphToken += 1
        let token = glassMorphToken

        panel.setHidden(true)
        container.isHidden = false
        container.startGlass(at: slots)
        container.glassSlotsOverride = {
            panel.slots(false)
        }

        container.morphFadeOut(duration: ChatInputView.glassMorphTransition.duration, fadeOut: ChatInputView.glassMorphFadeOut) { [weak self] in
            self?.completeGlassMorphOut(token)
        }

        glassMorphOutCompletion = { [weak self] in
            guard let self else {
                return
            }
            self.container.glassSlotsOverride = nil
            self.container.clearMorphFade()
            self.container.contentHidden = true
            self.container.isHidden = true
            panel.setHidden(false)
            self.container.updateLayout(transition: .immediate)
        }

        container.updateLayout(transition: ChatInputView.glassMorphTransition)
    }

    private func completeGlassMorphOut(_ token: Int) {
        guard token == glassMorphToken else {
            return
        }
        finishGlassMorph()
    }

    private func finishGlassMorph() {
        guard let completion = glassMorphOutCompletion else {
            return
        }
        glassMorphOutCompletion = nil
        glassMorphToken += 1
        completion()
    }

    private func reverseGlassMorphOut() -> ChatInputGlassSlots? {
        guard glassMorphOutCompletion != nil, let slots = container.visibleGlassSlots() else {
            return nil
        }
        glassMorphOutCompletion = nil
        glassMorphToken += 1
        container.glassSlotsOverride = nil
        return slots
    }

    private func observeNewsFeedAccess() {
        guard !newsFeedAccessObserved else {
            return
        }
        newsFeedAccessObserved = true
        var isSubscribing = true
        newsFeedAccessDisposable.set(((AppActions.perform(.chatInterfaceNewsFeedEnabled, chatInteraction.context) ?? .single(false)) |> deliverOnMainQueue).start(next: { [weak self] isEnabled in
            guard let self else {
                return
            }
            let previous = chatInputNewsBar(self.chatState, newsFeedEnabled: self.newsFeedAccess == true)
            self.newsFeedAccess = isEnabled
            if !isSubscribing, chatInputNewsBar(self.chatState, newsFeedEnabled: isEnabled) != previous {
                self.needUpdateChatState(with: self.chatState, self.window != nil)
            }
        }))
        isSubscribing = false
    }

    private func newsFeatureState(_ state: ChatState) -> ChatState {
        guard case let .newsChannel(_, right, left) = state else {
            return state
        }
        observeNewsFeedAccess()
        switch chatInputNewsBar(state, newsFeedEnabled: newsFeedAccess == true) {
        case .none, .news:
            return state
        case let .mute(isMuted):
            return .action(isMuted ? L.chat.inputUnmute : L.chat.inputMute, { chatInteraction in
                chatInteraction.toggleNotifications(nil)
            }, right: right, left: left)
        case .join:
            return .action(L.chat.inputJoin, { chatInteraction in
                chatInteraction.joinChannel()
            }, right: nil, left: nil, accent: true)
        }
    }

    public func needUpdateChatState(with state:ChatState, _ animated:Bool) -> Void {
        let state = setupState(newsFeatureState(state))
        CATransaction.begin()

        let startsDictation: Bool
        if case let .recording(recorder) = state {
            startsDictation = (recorder as? ChatRecordingAudioState)?.startsDictation == true
        } else {
            startsDictation = false
        }
        let morphsGlass = animated && canMorphGlass && !isTranscribing && !startsDictation
        let isInputState = state == .normal || state == .editing
        var morphInSlots: ChatInputGlassSlots?
        if morphsGlass, isInputState {
            morphInSlots = reverseGlassMorphOut()
            if morphInSlots == nil, container.isHidden, let panel = glassMorphPanel, let slots = panel.slots(true) {
                panel.setHidden(true)
                morphInSlots = slots
            }
        }
        finishGlassMorph()
        let inputVisibleSlots = morphsGlass && !isInputState && !container.isHidden ? container.visibleGlassSlots() : nil
        if let morphInSlots {
            morphGlassIn(from: morphInSlots)
        }

        if animated {
            inputDidUpdateLayout(animated: animated)
        }
        if morphInSlots != nil {
            container.updateLayout(transition: ChatInputView.glassMorphTransition)
        }

        let morphsOut: Bool
        if inputVisibleSlots == nil {
            morphsOut = false
        } else {
            switch state {
            case .normal, .editing, .botStart:
                morphsOut = false
            case let .block(string):
                morphsOut = !string.isEmpty
            default:
                morphsOut = true
            }
        }

        let chatInteraction = self.chatInteraction
        let wasRecording = recordingPanelView != nil || recordingPanel != nil

        let reusableActionView: ChatInputActionButtonView?
        let reusableNewsView: ChatInputNewsChannelView?
        let reusableSetupView: ChatInputSetupView?
        if case .setup = state, let view = stateView as? ChatInputSetupView {
            reusableSetupView = view
        } else {
            reusableSetupView = nil
        }
        if animated, case let .action(_, _, rightAddition, leftAddition, accent) = state, let view = stateView as? ChatInputActionButtonView, view.canUpdateInPlace(accent: accent, rightAdditionData: rightAddition, leftAdditionData: leftAddition) {
            reusableActionView = view
            reusableNewsView = nil
        } else if case .newsChannel = state, let view = stateView as? ChatInputNewsChannelView {
            reusableActionView = nil
            reusableNewsView = view
        } else if reusableSetupView != nil {
            reusableActionView = nil
            reusableNewsView = nil
        } else {
            reusableActionView = nil
            reusableNewsView = nil
            if let view = stateView {
                performSubviewRemoval(view, animated: animated)
                stateView = nil
            }
        }

        // Reset base controls to default visibility; cases below override.
        textView.isHidden = false
        container.hidesChipControls = false
        container.fieldHidden = false
        sendButton.isHidden = false
        if chatInteraction.mode.customChatLink == nil {
            setAttachHidden(container.hasChips)
        }

        // Recording panel — lazy create / reuse across same-kind transitions,
        // remove when the new state isn't `.recording`.
        var dictationPanelToActivate: ChatInputRecordingView?
        var dictationRecordingPanel: ChatInputRecordingPanel?
        if let document, case let .recording(recorder) = state {
            if recordingPanel == nil, let panel = ChatInputRecordingPanel(chatInteraction: chatInteraction, recorder: recorder) {
                dismissingRecordingPanel = nil
                recordingFrame = nil
                panel.glassInset = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 12 + sendButton.desiredSize.width)
                panel.sendCenterInWindow = { [weak self] in
                    guard let self, let frame = self.recordingFrame else { return nil }
                    return self.convert(NSMakePoint(frame.maxX - self.sendButton.desiredSize.width / 2, frame.minY + self.standart / 2), to: nil)
                }
                panel.updateLocalizationAndTheme(theme: currentChatTheme ?? theme)
                recordingPanel = panel
                panel.screen.attach(to: document, role: "recording", animated: animated)
                panel.setWindow(window as? Window)
                dictationRecordingPanel = panel
            }
        } else if case let .recording(recorder) = state {
            let current: ChatInputRecordingView
            var isNew = false
            if let view = recordingPanelView {
                current = view
            } else {
                current = ChatInputRecordingView(frame: NSMakeRect(12, 12, frame.width, standart), chatInteraction: chatInteraction, recorder: recorder)
                current.glassInset = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 12 + sendButton.desiredSize.width)
                self.recordingPanelView = current
                self.addSubview(current)
                dictationPanelToActivate = current
                isNew = true
            }
            current.updateLayout(size: current.frame.size, transition: .immediate)
            if isNew, animated {
                current.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
            }
        } else if let view = recordingPanelView {
            recordingPanelView = nil
            if animated {
                view.animateOut(completion: { [weak view] in
                    view?.removeFromSuperview()
                })
            } else {
                view.removeFromSuperview()
            }
        } else if let panel = recordingPanel {
            recordingPanel = nil
            if animated {
                dismissingRecordingPanel = panel
                panel.animateOut(completion: { [weak self, weak panel] in
                    panel?.setWindow(nil)
                    guard let self, let panel, self.dismissingRecordingPanel === panel else { return }
                    self.dismissingRecordingPanel = nil
                    self.composer?.publish(transition: nil)
                })
                panel.screen.detach(fade: ChatInputRecordingPanel.dismissFade)
            } else {
                panel.setWindow(nil)
                panel.screen.detach()
            }
        }

        if let document {
            if state == .selecting {
                if selectionProvider == nil, let provider = ChatInputSelectionProvider(chatInteraction: chatInteraction, theme: currentChatTheme ?? theme) {
                    selectionProvider = provider
                    provider.updateLayout(size: bounds.size, transition: .immediate)
                    provider.attach(to: document, animated: animated)
                }
            } else if let provider = selectionProvider {
                selectionProvider = nil
                provider.detach(animated: animated)
            }
        } else if state == .selecting {
            let current: MessageActionsPanelView
            var isNew = false
            if let view = messageActionsPanelView {
                current = view
            } else {
                current = MessageActionsPanelView(frame: bounds)
                current.prepare(with: chatInteraction)
                current.updateLocalizationAndTheme(theme: currentChatTheme ?? theme)
                self.messageActionsPanelView = current
                self.addSubview(current, positioned: .above, relativeTo: container as? NSView)
                current.updateLayout(size: current.frame.size, transition: .immediate)
                isNew = true
            }
            if isNew, animated {
                current.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
            }
        } else if let view = messageActionsPanelView {
            performSubviewRemoval(view, animated: animated)
            messageActionsPanelView = nil
        }

        let documentState: Bool
        if let stateProvider {
            stateProvider.update(state, animated: animated)
            stateProvider.updateLayout(size: bounds.size, transition: .immediate)
            documentState = true
        } else {
            documentState = false
        }

        func installState(_ make: () -> ChatInputStateView) {
            guard documentState else {
                installStateView(make())
                return
            }
            self.container.setContentOpacity(0.0, animated: animated)
            if !morphsOut {
                self.container.contentHidden = true
                self.container.isHidden = true
            }
        }

        func installStateView(_ view: ChatInputStateView, hideContainer: Bool = true) {
            self.stateView = view
            self.addSubview(view)
            if morphsOut {
                view.updateLayout(size: view.frame.size, transition: .immediate)
            }
            if animated {
                view.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
            }
            self.container.setContentOpacity(0.0, animated: animated)
            if !morphsOut {
                self.container.contentHidden = true
                if hideContainer {
                    self.container.isHidden = true
                }
            }
        }

        switch state {
        case .normal, .editing:
            self.container.contentHidden = false
            self.container.setContentOpacity(1.0, animated: animated)
            if isTranscribing {
                container.updateLayout(transition: .immediate)
                for ghost in [attachGhost, container.textGhost, voiceGhost, botMenuGhost, keyboardGhost].compactMap({ $0 }) {
                    ghost.layer?.removeAllAnimations()
                    ghost.appearanceContainer.layer?.removeAllAnimations()
                    ghost.effectView.layer?.removeAllAnimations()
                }
                container.rootGlass?.stopAnimations()
            }
            self.container.isHidden = false
            if wasRecording, animated, morphInSlots == nil, !isTranscribing {
                self.container.animateAppear(from: 0.1, duration: 0.25, timingFunction: .spring)
            }
        case .selecting:
            self.container.setContentOpacity(0.0, animated: animated)
            if !morphsOut {
                self.container.contentHidden = true
                self.container.isHidden = true
            }
        case let .block(string):
            if !string.isEmpty {
                installState {
                    let view = ChatInputBlockView(frame: bounds)
                    view.update(text: string, context: chatInteraction.interactionContext)
                    return view
                }
            }
        case let .action(text, action, rightAddition, leftAddition, accent):
            if let view = reusableActionView {
                view.update(text: text, action: action, chatInteraction: chatInteraction, rightAdditionData: rightAddition, leftAdditionData: leftAddition, accent: accent, animated: true)
            } else {
                installState {
                    let view = ChatInputActionButtonView(frame: bounds)
                    view.update(text: text, action: action, chatInteraction: chatInteraction, rightAdditionData: rightAddition, leftAdditionData: leftAddition, accent: accent)
                    return view
                }
            }
        case let .newsChannel(data, rightAddition, leftAddition):
            if let view = reusableNewsView {
                view.update(data: data, chatInteraction: chatInteraction, rightAdditionData: rightAddition, leftAdditionData: leftAddition, animated: animated)
            } else {
                installState {
                    let view = ChatInputNewsChannelView(frame: bounds)
                    view.update(data: data, chatInteraction: chatInteraction, rightAdditionData: rightAddition, leftAdditionData: leftAddition, animated: false)
                    return view
                }
            }
        case let .botStart(text, action):
            installState {
                let view = ChatInputActionButtonView(frame: bounds)
                view.update(text: text, action: action, chatInteraction: chatInteraction, isBot: true)
                return view
            }
        case let .frozen(action):
            installState {
                let view = ChatInputFrozenView(frame: bounds)
                view.update(action: action, chatInteraction: chatInteraction)
                return view
            }
        case let .setup(panel):
            if let view = reusableSetupView {
                view.update(panel: panel, animated: animated)
            } else {
                installState {
                    let view = ChatInputSetupView(frame: bounds)
                    view.loomContext = chatInteraction.interactionContext
                    view.updateLocalizationAndTheme(theme: currentChatTheme ?? theme)
                    view.update(panel: panel, animated: false)
                    return view
                }
            }
        case .recording:
            if isTranscribing || startsDictation {
                container.hidesChipControls = true
                container.contentHidden = false
                container.resetContentOpacity()
                container.isHidden = false
                textView.isHidden = false
                container.fieldHidden = false
                setAttachHidden(true)
                sendButton.isHidden = false
            } else if !morphsOut {
                textView.isHidden = true
                container.fieldHidden = true
                setAttachHidden(true)
                sendButton.isHidden = true
                self.container.isHidden = true
            }
            inputDidUpdateLayout(animated: animated)
        case let .restricted(text):
            installState {
                let view = ChatInputRestrictedView(frame: bounds)
                view.loomContext = chatInteraction.interactionContext
                view.update(text: text)
                return view
            }
        }

        if morphsOut, let inputVisibleSlots {
            morphGlassOut(into: glassMorphPanel, from: inputVisibleSlots)
        }

        if let document, let lock = textLock(chatInteraction.presentation), state == .normal {
            let context = chatInteraction.interactionContext
            shownTextLock = lock
            disallowAction = { [weak document] in
                document?.pasteIntoDisallow()
            }
            document.onDisallow = { [weak self] in
                guard let self, let lock = self.shownTextLock else { return }
                if let boosts = lock.boosts {
                    self.chatInteraction.boostToUnrestrict(.unblockText(boosts))
                } else {
                    showModalText(for: context.window, text: lock.restriction, theme: self.currentChatTheme ?? theme)
                }
            }
            document.setDisallow(lock)
        } else if let text = chatInteraction.presentation.textRestriction, state == .normal {
            let context = chatInteraction.interactionContext
            let current: Control
            if let view = self.disallowText {
                current = view
            } else {
                current = Control(frame: textView.frame)
                self.container.mountContent(current)
                self.disallowText = current
            }
            current.removeAllHandlers()
            current.set(handler: { [weak self] _ in
                showModalText(for: context.window, text: text, theme: self?.currentChatTheme ?? theme)
            }, for: .Click)
            current.setAccessibilityLabel(text)
            current.set(cursor: .arrow, for: .Normal)
            current.set(cursor: .arrow, for: .Highlight)
            current.set(cursor: .arrow, for: .Hover)
        } else if let view = self.disallowText {
            performSubviewRemoval(view, animated: animated)
            self.disallowText = nil
        } else if disallowAction != nil {
            disallowAction = nil
            shownTextLock = nil
            document?.setDisallow(nil)
        }

        CATransaction.commit()
        dictationPanelToActivate?.startDictation()
        dictationRecordingPanel?.startDictation()
    }
    
    private func restoreComposerSelection(_ selection: Range<Int>) {
        guard isTranscribing || chatInteraction.mode.customChatContents is ChatCustomComposer else { return }
        let length = textView.inputView.string.utf16.count
        let lower = max(0, min(selection.lowerBound, length))
        let upper = max(lower, min(selection.upperBound, length))
        let range = NSRange(location: lower, length: upper - lower)
        if textView.inputView.selectedRange() != range {
            textView.inputView.setSelectedRange(range)
        }
    }

    public func updateInput(_ state:ChatPresentationInterfaceState, prevState: ChatPresentationInterfaceState, animated:Bool = true, initial: Bool = false) -> Void {
        applyInput(state, prevState: prevState, animated: animated, updatesLoomActions: true)
    }

    private func applyInput(_ state: ChatPresentationInterfaceState, prevState: ChatPresentationInterfaceState, animated: Bool, updatesLoomActions: Bool) {
        
        let textLocked = state.textRestriction != nil && state.state == .normal
        if textLocked {
            textView.inputView.isEditable = false
            textView.isHidden = false
        } else {
            switch state.state {
            case .normal, .editing:
                textView.inputView.isEditable = true
                textView.isHidden = false
            case let .block(string):
                textView.isHidden = !string.isEmpty
            default:
                textView.inputView.isEditable = false
            }
        }
        
        let input = textLocked ? ChatTextInputState() : state.effectiveInput
        
        if isTranscribing, !textLocked {
            textView.inputView.isEditable = true
            textView.isHidden = false
        }
        self.textView.interactions.inputIsEnabled = self.isEnabled()
        let animatesInputLayout = self.animatesInputLayout
        self.animatesInputLayout = animated && animatesInputLayout
        self.textView.set(input)
        self.animatesInputLayout = animatesInputLayout
        restoreComposerSelection(input.selectionRange)
        let placeholder = textPlaceholder
        if composer == nil || textView.placeholder != placeholder {
            self.textView.placeholder = placeholder
            self.textView.inputView.setAccessibilityLabel(placeholder)
        }
        
        if prevState.effectiveInput.inputText.isEmpty {
            self.textView.scrollToCursor()
        }

        if state.effectiveInput != prevState.effectiveInput {
            if state.effectiveInput.inputText.count != prevState.effectiveInput.inputText.count {
                self.textView.scrollToCursor()
            }
        }
        
        if chatInteraction.interactionContext.peerId != chatInteraction.peerId, let peer = chatInteraction.presentation.peer, !peer.isChannel && !markNextTextChangeToFalseActivity {
            sendActivityDisposable.set((Signal<Bool, NoError>.single(!state.effectiveInput.inputText.isEmpty) |> then(Signal<Bool, NoError>.single(false) |> delay(4.0, queue: Queue.mainQueue()))).start(next: { [weak self] isPresent in
                if let chatInteraction = self?.chatInteraction, let peer = chatInteraction.presentation.peer, !peer.isChannel && chatInteraction.presentation.state != .editing {
                    if self?.chatInteraction.peerIsAccountPeer == true {
                        chatInteraction.interactionContext.account.updateLocalInputActivity(peerId: .init(peerId: peer.id, category: chatInteraction.mode.activityCategory(chatInteraction.chatLocation.threadId)), activity: .typingText, isPresent: isPresent)
                    }
                }
            }))
        }
        markNextTextChangeToFalseActivity = false
        
        if let composer {
            if updatesLoomActions {
                composer.actions.applyPresentation(state, oldValue: prevState, animated: animated)
            }
        }
        
    }
    private var updateFirstTime: Bool = true
    public func updateAdditions(_ state:ChatPresentationInterfaceState, _ animated:Bool = true) -> Void {
        accessory.update(with: state, context: chatInteraction.interactionContext, animated: animated)

        accessoryDisposable.set(accessory.nodeReady.get().start(next: { [weak self] animated in
            self?.updateAccesory(animated: animated)
        }))
        let placeholder = textPlaceholder
        self.textView.placeholder = placeholder
        self.textView.inputView.setAccessibilityLabel(placeholder)
    }
    
    public func updatePlaceholder() {
        let placeholder = textPlaceholder
        self.textView.placeholder = placeholder
        self.textView.inputView.setAccessibilityLabel(placeholder)
    }
    
    private func updateAccesory(animated: Bool) {
        self.accessory.measureSize(self.container.fieldFrame.width - 35)
        self.inputDidUpdateLayout(animated: animated)
        if self.updateFirstTime {
            self.updateFirstTime = false
            self.textView.scrollToCursor()
        }
    }
    
    
    public func updateAttachments(_ inputState:ChatPresentationInterfaceState, _ animated:Bool = true) -> Void {
        if let composer {
            let hasMenu = inputState.botMenu.map { !$0.isEmpty } ?? false
            var updated = composer.setBotMenuVisible(hasMenu, animated: animated)
            var anim = animated
            let hasSendAs = inputState.sendAsPeers?.isEmpty == false
            if let peers = inputState.sendAsPeers, !peers.isEmpty, inputState.state == .normal, let sendAs = composer.prepareSendAs() {
                if !sendAs.isVisible {
                    let returns = animated && sendAsHiddenByState && window != nil
                    anim = returns
                    sendAs.setVisible(true, animated: returns)
                    updated = true
                }
                sendAs.update(peers, currentPeerId: inputState.currentSendAsPeerId ?? chatInteraction.interactionContext.peerId, chatInteraction: chatInteraction, animated: animated, photoSize: 34)
            } else if let sendAs = composer.sendAs, sendAs.isVisible {
                sendAs.setVisible(false, animated: animated)
                updated = true
            }
            sendAsHiddenByState = hasSendAs && inputState.state != .normal
            if updated {
                updateLayout(size: frame.size, transition: anim ? .animated(duration: 0.2, curve: .easeOut) : .immediate)
            }
            return
        }
    }

    public func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        if let document {
            document.batch { applyLayout(size: size, transition: transition) }
        } else {
            applyLayout(size: size, transition: transition)
        }
    }

    private func applyLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        // keyboardGlass + bottomView positioning lives in ChatInputContainerView
        // now (they're its subviews); ChatInputView just sets the container frame.

        placeMessageEffectBadge(width: size.width)

        if let markup = replyMarkupModel, markup.hasButtons, let view = markup.view {
            markup.measureSize(ChatInputView.replyMarkupWidth(for: size.width))
            transition.updateFrame(view: view, frame: NSMakeRect(0, 0, markup.size.width, markup.size.height))
            updateReplyMarkupDocumentSize()
            markup.layout(transition: transition)
        } else if let host = replyMarkupLoom, host.screen.isAttached {
            host.updateWidth(ChatInputView.replyMarkupWidth(for: size.width), transition: transition)
            composer?.keyboardHeight = host.height
        } else if let host = replyMarkupLoom, let content = host.view.superview {
            let width = ChatInputView.replyMarkupWidth(for: size.width)
            host.updateWidth(width, transition: transition)
            transition.updateFrame(view: content, frame: NSMakeRect(0, 0, width, host.height))
            updateReplyMarkupDocumentSize()
        }

        if let view = stateView {
            transition.updateFrame(view: view, frame: size.bounds)
            view.updateLayout(size: size, transition: .immediate)
        }
        stateProvider?.updateLayout(size: size, transition: .immediate)
        selectionProvider?.updateLayout(size: size, transition: transition)

        // The container fills ChatInputView so every child it lays out
        // (contentView, textFieldContainer, glass, keyboard markup) is inside
        // its frame and hit-tests by default. Its internal layout uses the
        // stored `bottomHeight` to shift the input row UP above the keyboard
        // markup area when shown.
        container.setFrame(size.bounds, transition: transition)
        container.bottomHeight = bottomHeight
        updateOverhang()
        container.updateLayout(transition: transition)

        if let view = recordingPanelView {
            let edge: CGFloat = 12
            let sendWidth = sendButton.desiredSize.width
            let sendMinX = size.width - edge - sendWidth
            let recContentY = container.contentOriginY
            let totalHeight = isTranscribing ? contentHeight(for: size.width) : standart

            let panelMinX: CGFloat = edge
            let panelWidth = size.width - edge - panelMinX
            let panelFrame = NSMakeRect(panelMinX, recContentY, panelWidth, totalHeight)
            transition.updateFrame(view: view, frame: panelFrame)

            let sendCenter = NSMakePoint(sendMinX + sendWidth / 2, totalHeight - standart / 2)
            view.updateSendButtonCenter(NSMakePoint(sendCenter.x - panelMinX, sendCenter.y), transition: transition)
            view.updateLayout(size: panelFrame.size, transition: transition)
        }

        if let view = disallowText {
            transition.updateFrame(view: view, frame: textView.frame)
        }

        if let view = messageActionsPanelView {
            transition.updateFrame(view: view, frame: size.bounds)
            view.updateLayout(size: size, transition: .immediate)
        }

        guard let superview = superview else { return }
        textInteractions.max_height = floorToScreenPixels(backingScaleFactor, superview.frame.height / 2) + 50.0

    }

    public func updateFloatingColumnAnchor(_ anchor: NSPoint?, transition: ContainedViewLayoutTransition) {
        recordingPanelView?.updateColumnAnchor(anchor, transition: transition)
        recordingPanel?.updateColumnAnchor(anchor, transition: transition)
    }
    
    
    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        placeMessageEffectBadge(width: bounds.width)
    }

    public override func layout() {
        super.layout()
        placeMessageEffectBadge(width: bounds.width)
        if document != nil {
            updateOverhang()
            if let composer {
                composer.publish(transition: nil)
            } else {
                document?.scheduleSync()
            }
        }
    }
    
    
    public var stringValue:String {
        return textView.string() 
    }
    
    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    public required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }
    
    
    /// Compose + send the inline (text-only) editor's current content. Mirrors the modal editor's send:
    /// structural content → a rich `InstantPage` message (routed through `sendMessage`, which keeps the
    /// slow-mode / permission checks + the empty-content guard); content reduced to plain text → a normal
    /// text+entities message; empty → an error.
    /// Return inside the inline editor → send. `sendMessage` flushes the live editor into the draft (and runs
    /// the empty-content guard); here we just surface the empty error early for the common no-content case.
    private func sendInlineRichDraft() {
        if let blocks = container.richDraftPreview?.currentOutgoing(), !richTextOutgoingHasContent(blocks) {
            showModalText(for: chatInteraction.interactionContext.window, text: L.chatInput.emptyMessageError, theme: currentChatTheme ?? theme)
            return
        }
        chatInteraction.sendMessage(false, nil, chatInteraction.presentation.messageEffect)
    }

    public func inputDidUpdateLayout(animated: Bool) {
        delegate?.inputChanged(height: height(for: self.frame.width), animated: animated)
    }
    
    public var currentActionView: NSView {
        return self.sendButton.currentActionView
    }

    static func sendButtonState(
        from value: ChatPresentationInterfaceState,
        hasRichDraft: Bool = false,
        canStopIncomingStreamingMessage: Bool = false
    ) -> ChatInputSendModel.State {
        let input = value.inputForSending
        let canSendText = value.textRestriction == nil
        let hasRichDraft = hasRichDraft && canSendText
        let isInlineLoading: Bool = {
            if canSendText, let query = value.inputQueryResult, case let .contextRequestResult(peer, data) = query {
                if let address = peer.addressName, "@\(address)" != input.inputText {
                    return data == nil
                }
            }
            return false
        }()

        let hasInlineRequest: Bool = {
            if canSendText, let query = value.inputQueryResult, case .contextRequestResult = query {
                return true
            }
            return false
        }()

        let slowModeActive = ((value.slowMode?.timeout != nil && !value.restrictedByBoosts) || value.boostNeed > 0)
            && value.interfaceState.editState == nil
            && !isInlineLoading
            && !hasInlineRequest

        let hasContent = !input.inputText.isEmpty
            || !value.interfaceState.forwardMessageIds.isEmpty
            || value.state == .editing
            || value.chatMode.customChatLink != nil
            || hasRichDraft   // a structural rich draft is sendable even though the text input is empty

        let kind: ChatInputSendModel.State.Kind
        if canStopIncomingStreamingMessage && !(hasContent && value.chatMode.customChatContents is ChatCustomComposer) {
            kind = .stop
        } else if slowModeActive {
            let text: String
            if let timeout = value.slowMode?.timeout, timeout >= 0 {
                let minutes = timeout / 60
                let seconds = timeout % 60
                text = String(format: "%@:%@", minutes < 10 ? "0\(minutes)" : "\(minutes)", seconds < 10 ? "0\(seconds)" : "\(seconds)")
            } else {
                text = ""
            }
            kind = .slowMode(text: text, isBoost: value.boostNeed > 0)
        } else if hasInlineRequest && !isInlineLoading {
            kind = .inlineCancel
        } else if hasContent, let stars = value.sendPaidMessageStars {
            let messagesCount = (canSendText && !value.interfaceState.inputState.inputText.isEmpty ? 1 : 0) + value.interfaceState.forwardMessages.count
            kind = .paidStars(amount: stars.value * Int64(messagesCount))
        } else if hasContent {
            kind = .send
        } else {
            kind = .voice
        }

        let isSendEnabled: Bool = value.chatMode.customChatLink == nil || !input.inputText.isEmpty

        return ChatInputSendModel.State(
            kind: kind,
            isEditing: value.state == .editing,
            isSendEnabled: isSendEnabled,
            isInlineLoading: isInlineLoading
        )
    }
    public var emojiView: NSView {
        return composer?.actions.emojiView ?? self
    }
    public func makeSpoiler() {
        self.textView.inputApplyTransform(.attribute(TextInputAttributes.spoiler))
    }
    public func makeUnderline() {
        self.textView.inputApplyTransform(.attribute(TextInputAttributes.underline))
    }
    public func makeQuote() {
        self.textView.inputApplyTransform(.attribute(TextInputAttributes.quote))
    }
    public func makeStrikethrough() {
        self.textView.inputApplyTransform(.attribute(TextInputAttributes.strikethrough))
    }
    public func makeBold() {
        self.textView.inputApplyTransform(.attribute(TextInputAttributes.bold))
    }
    public func removeAllAttributes() {
        self.textView.inputApplyTransform(.clear)
    }
    public func makeUrl() {
        self.textView.inputApplyTransform(.url)
    }
    public func makeItalic() {
        self.textView.inputApplyTransform(.attribute(TextInputAttributes.italic))
    }
    public func makeMonospace() {
        self.textView.inputApplyTransform(.attribute(TextInputAttributes.monospace))
    }
    
    public override func becomeFirstResponder() -> Bool {
        // Focus the inline rich editor when one is active (the plain field is hidden), so the draft is editable.
        if let editor = container.richDraftPreview?.editorResponder {
            return window?.makeFirstResponder(editor) ?? false
        }
        return self.textView.inputView.becomeFirstResponder()
    }
    
    public func makeFirstResponder()  {
        self.window?.makeFirstResponder(self.responder)
    }
    
    
    deinit {
        messageEffectArtworkDisposable.dispose()
        messageEffectPlayer?.removeFromSuperview()
        messageEffectFlight?.removeFromSuperview()
        pluginAccessory?.close()
        if self.hasPendingInlineRichDraftStore {
            self.storeInlineRichDraft(threadId: self.chatInteraction.chatLocation.threadId)
        }
        self.inlineRichDraftStoreDisposable.dispose()
        self.accessoryDisposable.dispose()
        self.rtfAttachmentsDisposable.dispose()
        richTextImportDisposable.dispose()
        self.richDraftDisposable.dispose()
        self.incomingTypingDraftDisposable.dispose()
        self.newsFeedAccessDisposable.dispose()
        self.chatInteraction.interactionContext.window.remove(object: self, for: .Return)
        self.chatInteraction.interactionContext.window.remove(object: self, for: .Delete)
        self.chatInteraction.interactionContext.window.remove(object: self, for: .Z, modifierFlags: [.command], forceCheckFlags: true)
        self.chatInteraction.interactionContext.window.remove(object: self, for: .Z, modifierFlags: [.command, .shift], forceCheckFlags: true)
        presentationDisposable.dispose()
    }
    
    public func isEnabled() -> Bool {
        if let editState = chatInteraction.presentation.interfaceState.editState {
            if editState.loadingState != .none {
                return false
            }
        }
        if case let .customChatContents(contents) = chatInteraction.mode,
           contents.kind == .welcomeMessages,
           chatState != .editing,
           let limit = contents.messageLimit,
           let historyCount = chatInteraction.presentation.historyCount,
           historyCount >= limit {
            return false
        }
        return ((self.chatState == .normal || isTranscribing) && chatInteraction.presentation.textRestriction == nil) || self.chatState == .editing
    }
    
    
    public func copyAttributedString(_ attributedString: NSAttributedString!) -> Bool {
        return LinkHooks.shared.globalLinkExecutor().copyAttributedString(attributedString)
    }
    
    static func pasteboardHasMedia(_ pasteboard: NSPasteboard) -> Bool {
        let types = pasteboard.types ?? []
        return types.contains(.fileURL) || types.contains(.png) || types.contains(.tiff) || types.contains(NSPasteboard.PasteboardType("public.jpeg"))
    }

    public func processPaste(_ pasteboard: NSPasteboard) -> Bool {
        let analyticsContext = chatInteraction.captureAnalyticsContext()
        
        let interaction = self.chatInteraction
        
        defer {
            DispatchQueue.main.async { [weak self] in
                self?.textView.scrollToCursor()
            }
        }
        
        if let window = _window, self.chatState == .normal || self.chatState == .editing {

            // Pasting a selection copied from a rendered rich-text message → open the rich editor seeded with
            // it (instead of dropping it into the plain input), preserving inline formatting AND formulas
            // (which the flat clipboard can't carry). The attributed selection is archived by the copy path.
            // A media-bearing rich message → refetch it and seed the editor with its FULL content (media
            // included); the flat Document below can't carry media.
            if #available(macOS 12, *), interaction.interactionContext.appConfiguration.isRichTextEditorEnabled, !interaction.assistantLayout, let refData = pasteboard.data(forType: .kRichTextMessageRef),
               let ref = String(data: refData, encoding: .utf8) {
                let parts = ref.split(separator: ":").compactMap { Int64($0) }
                if parts.count == 3 {
                    let messageId = MessageId(peerId: PeerId(parts[0]), namespace: Int32(clamping: parts[1]), id: Int32(clamping: parts[2]))
                    showRichTextEditor(chatInteraction: interaction, refetching: messageId)
                    return true
                }
            }
            if #available(macOS 12, *), interaction.interactionContext.appConfiguration.isRichTextEditorEnabled, !interaction.assistantLayout, let data = pasteboard.data(forType: .kRichTextMessage),
               let document = try? JSONDecoder().decode(Document.self, from: data) {
                showRichTextEditor(chatInteraction: interaction, seeding: document)
                return true
            }
            if #available(macOS 12, *), interaction.interactionContext.appConfiguration.isRichTextEditorEnabled, !interaction.assistantLayout, let data = pasteboard.data(forType: .richTextEditorFragment),
               let document = try? JSONDecoder().decode(Document.self, from: data), !document.blocks.isEmpty {
                showRichTextEditor(chatInteraction: interaction, seeding: document)
                return true
            }

            if let string = pasteboard.string(forType: .string) {
                interaction.update { current in
                    if let disabled = current.interfaceState.effectiveComposeDisableUrlPreview, disabled.lowercased() == string.lowercased() {
                        return current.updatedInterfaceState {$0.withUpdatedEffectiveComposeDisableUrlPreview(nil)}
                    }
                    return current
                }
            }
            
            if let contents = interaction.mode.customChatContents, interaction.presentation.interfaceState.editState == nil, !ChatInputView.pasteboardHasMedia(pasteboard), let string = pasteboard.string(forType: .string), let token = contents.pasteToken(for: string) {
                textView.inputView.insertText(token, replacementRange: textView.inputView.selectedRange())
                return true
            }

            let result = InputPasteboardParser.proccess(pasteboard: pasteboard, chatInteraction: interaction, window: window)
            if result {
                if let disallowAction {
                    disallowAction()
                    textView.shake(beep: true)
                    return true
                } else if let disallowText = disallowText {
                    disallowText.send(event: .Click)
                    textView.shake(beep: true)
                    return true
                } else {
                    if let data = pasteboard.data(forType: .kInApp) {
                        let decoder = AdaptedPostboxDecoder()
                        if let decoded = try? decoder.decode(ChatTextInputState.self, from: data) {
                            let state = decoded.unique(isPremium: interaction.interactionContext.isPremium)
                            
                            interaction.appendText(state.attributedString())
                            
                            return true
                        }
                    }
                    if let imported = InputPasteboardParser.attributedText(pasteboard) {
                        richTextImportDisposable.paste(imported, interaction: interaction) { [weak self, weak interaction] attributed, insert in
                            guard let self, let interaction else { return }
                            let (attributed, attachments) = attributed.applyRtf()
                            let attachmentAction = interaction.captureDeferredSendAction()
                            
                            if !attachments.isEmpty {
                                let journey = interaction.makeMediaAnalyticsJourney(context: analyticsContext, entry: .clipboard, mode: .media)
                                journey?.preparing()
                                self.rtfAttachmentsDisposable.set((prepareTextAttachments(attachments) |> deliverOnMainQueue).start(next: { [weak self] urls in
                                    if !urls.isEmpty, attachmentAction.takeIfCurrent(), let interaction = self?.chatInteraction {
                                        interaction.showPreviewSender(urls, true, attributed, analyticsContext: analyticsContext, journey: journey)
                                    } else if urls.isEmpty {
                                        journey?.fail(.preparation)
                                    }
                                }))
                            } else {
                                insert(attributed)
                            }
                        }
                        return true
                    }
                }
            }
            return !result
        }
        
        return self.chatState != .normal
    }
    
}

extension ChatInputView: ChatInputMenuAnchoring {
    var inputMenuInteraction: ChatInteraction {
        chatInteraction
    }
}
