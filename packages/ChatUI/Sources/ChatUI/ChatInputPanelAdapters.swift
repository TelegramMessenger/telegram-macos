import AppAnalytics
import TelegramMedia
import ChatCore
import ChatHistoryModel
import ChatInputPanel
import Cocoa
import InputDataUI
import InputTextView
import LoomUI
import Postbox
import RichTextEditorCore
import SwiftSignalKit
import LoomAppKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

private let installChatInputPanelHooksOnce: Void = {
    ChatInputPanelBundle.overrideBundle = Bundle.module
    var hooks = ChatInputPanelHooks()
    hooks.contextQueryRange = { input, includeContext in
        textInputStateContextQueryRangeAndType(input, includeContext: includeContext)?.0
    }
    hooks.isSilentSendShortcut = { event in
        ChatSilentSendShortcut.matches(event)
    }
    hooks.showWalletSendMoney = { chatInteraction, user, flyIntoChat, morphRegion in
        if #available(macOS 10.15, *) {
            showWalletSendMoney(chatInteraction: chatInteraction, recipient: .peer(user), flyIntoChat: flyIntoChat, morphRegion: morphRegion)
        }
    }
    hooks.showRichTextEditor = { chatInteraction, seed, morphRegion in
        guard #available(macOS 12, *) else { return }
        showRichTextEditor(chatInteraction: chatInteraction, seed: seed, morphRegion: morphRegion)
    }
    hooks.makeRichDraftPreview = {
        if #available(macOS 12, *) { return ChatRichDraftEditorMount() }
        return ChatReadOnlyRichDraftMount()
    }
    hooks.makeDocumentPasteCoordinator = {
        ChatDocumentPasteCoordinator()
    }
    hooks.processPasteboard = { pasteboard, chatInteraction, window in
        InputPasteboardParser.proccess(pasteboard: pasteboard, chatInteraction: chatInteraction, window: window)
    }
    hooks.pasteboardRichText = { pasteboard in
        InputPasteboardParser.richText(pasteboard)
    }
    hooks.launchVoiceSendFlight = { interaction, overlay in
        interaction.voiceSendFlight?.launch(overlay: overlay) ?? false
    }
    hooks.isRecordingNavigationHit = { window, point in
        ChatScreenChromeHost.isRecordingNavigationHit(in: window, at: point)
    }
    ChatInputPanelHooks.shared = hooks
}()

func installChatInputPanelHooksIfNeeded() {
    _ = installChatInputPanelHooksOnce
}

@available(macOS 10.15, *)
public extension AppAction where Input == (any ChatWalletContext, ChatWalletSendRecipient, ChatWalletSendHandlers, AnalyticsContext, (() -> ModalMorphRegion?)?), Output == Void {
    static var chatInputPresentWalletSend: Self { .init("chatInput.presentWalletSend") }
}

@available(macOS 10.15, *)
func showWalletSendMoney(chatInteraction: ChatInteraction, recipient: ChatWalletSendRecipient, flyIntoChat: Bool, morphRegion: (() -> ModalMorphRegion?)? = nil) {
    let context = chatInteraction.context
    let peerId: PeerId
    switch recipient {
    case let .peer(user):
        peerId = user.id
    case .address:
        peerId = chatInteraction.peerId
    }
    let analyticsContext = chatInteraction.captureAnalyticsContext().restricting(peerId: peerId)
    let presentation = analyticsContext.beginPresentation()
    defer { withExtendedLifetime(presentation) {} }
    guard let walletContext = AppActions.perform(.chatInputWalletContext, context) ?? nil else {
        return
    }
    var acceptedTransferAnimation = false
    let handlers = ChatWalletSendHandlers(transferAnimationWillStart: !flyIntoChat ? nil : { [weak chatInteraction] id in
        let presentation = analyticsContext.beginPresentation()
        withExtendedLifetime(presentation) { chatInteraction?.walletTransferAnimation?.prepare(id: id) }
    }, transferAnimation: !flyIntoChat ? nil : { [weak chatInteraction] id, source in
        let presentation = analyticsContext.beginPresentation()
        defer { withExtendedLifetime(presentation) {} }
        acceptedTransferAnimation = chatInteraction?.walletTransferAnimation?.receive(id: id, source: source) ?? false
        return acceptedTransferAnimation
    }, completed: { [weak chatInteraction] in
        let presentation = analyticsContext.beginPresentation()
        defer { withExtendedLifetime(presentation) {} }
        if !acceptedTransferAnimation {
            chatInteraction?.scrollToLatest(true)
        }
    })
    AppActions.perform(.chatInputPresentWalletSend, context, (walletContext, recipient, handlers, analyticsContext, morphRegion))
}

extension ChatActionChipsLoom: ChatInputActionChipsHost {
    var actionChipsPartPrefix: String? {
        screen.isAttached ? screen.prefix : nil
    }

    var actionChipsOverhangHeight: CGFloat {
        overhang
    }

    var actionChipsFadeDuration: Double {
        Self.fadeDuration
    }

    func actionChipsFrame(field: NSRect) -> NSRect {
        frame(field: field)
    }
}

extension ChatDocumentPasteCoordinator: ChatInputDocumentPasteCoordinator {}

extension ChatControllerView {
    public var composerInputView: NSView {
        _ = installChatInputPanelHooksOnce
        return inputView.view
    }
}

extension ChatInteraction: ChatVoiceTranscriptionInteraction {
    public func dictationChatLanguageSignal() -> Signal<String?, NoError> {
        if let floor = hiddenChatsFloor {
            return chatDictationLanguage(visibleHistory: hiddenChatsVisibleHistory(context: context, peerId: peerId, threadId: chatLocation.threadId, floor: floor))
        }
        return chatDictationLanguage(context: context, peerId: peerId)
    }

    public func prepareAudioFileTranscriptionClip(_ clip: Data, trimRange: Range<Double>?) -> Signal<(Data, Double), AudioFileTranscriptionError> {
        prepareAudioFileTranscription(clip, trimRange: trimRange)
    }

    public func audioFileTranscriptionErrorDescription(_ error: AudioFileTranscriptionError) -> String {
        audioFileTranscriptionErrorText(error)
    }
}

extension ChatInteraction: InputContextInteraction {
    public func launchMediaSendFlight(_ view: LoomView, _ rect: CGRect, _ layer: CALayer, _ mediaId: MediaId) {
        guard let mediaSendFlight else { return }
        if let flight = ChatMediaSendFlightSource(view: view, rect: rect, sourceLayer: layer) {
            mediaSendFlight.launch(flight, mediaId: mediaId)
        }
    }
}

extension ChatControllerView {
    public func showTranscriptionAura(context: any AccountContextProtocol) -> ChatVoiceTranscriptionLoom? {
        let loom = ChatVoiceTranscriptionLoom(context: context)
        hideTranscriptionView(animated: false)
        inputView.setTranscribing(true)
        guard let loom, let document = inputView.document else { return nil }
        transcriptionLoom = loom
        loom.show(in: document)
        layoutTranscriptionLoom(transition: .immediate)
        return loom
    }

    func layoutTranscriptionLoom(transition: ContainedViewLayoutTransition) {
        layoutDictationEnhanceLoom(transition: transition)
        guard let loom = transcriptionLoom else { return }
        loom.updateLayout(frame: inputView.transcriptionFrame(in: loom.screen.view.superview ?? inputView.view), transition: transition)
    }

    public func showDictationEnhanceLoom(_ loom: ChatDictationEnhanceLoom) -> Bool {
        if let current = dictationEnhanceLoom, current !== loom {
            current.remove(animated: false)
        }
        dictationEnhanceLoom = loom
        loom.fieldGap = dictationGap
        loom.placement = { [weak screenLayout] field, anchor, size, scale, attached in
            screenLayout?.dictation(field: field, anchor: anchor, size: size, scale: scale, attached: attached) ?? .zero
        }
        loom.updateLocalizationAndTheme(theme: theme)
        loom.show(in: inputView)
        inputView.dictationEnhance = loom
        layoutDictationEnhanceLoom(transition: .immediate)
        loom.animateIn()
        return true
    }

    public func hideDictationEnhanceLoom(_ loom: ChatDictationEnhanceLoom, animated: Bool) {
        if dictationEnhanceLoom === loom {
            dictationEnhanceLoom = nil
        }
        guard loom.isShown else { return }
        loom.remove(animated: animated && window != nil)
    }

    func layoutDictationEnhanceLoom(transition: ContainedViewLayoutTransition) {
        guard let loom = dictationEnhanceLoom, let container = loom.flowContainer else { return }
        loom.updateLayout(field: inputView.transcriptionFrame(in: container), transition: transition)
    }
}
