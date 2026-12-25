import Foundation
import AppAnalytics; import LoomCore
import TelegramMedia
import ChatCore
import ChatHistoryModel
import ChatInputPanel
import InputDataUI
import LoomUI
import Postbox
import RichTextEditorCore
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

private let installChatInputPanelHooksOnce: Void = {
    var hooks = ChatInputPanelHooks()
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

extension ChatInteraction: ChatVoiceTranscriptionInteraction {
    public func dictationChatLanguageSignal() -> Signal<String?, NoError> {
        if let floor = hiddenChatsFloor {
            return chatDictationLanguage(visibleHistory: hiddenChatsVisibleHistory(context: context, peerId: peerId, threadId: chatLocation.threadId, floor: floor))
        }
        return chatDictationLanguage(engine: context.engine, peerId: peerId)
    }

    public func prepareAudioFileTranscriptionClip(_ clip: Data, trimRange: Range<Double>?) -> Signal<(Data, Double), AudioFileTranscriptionError> {
        prepareAudioFileTranscription(clip, trimRange: trimRange)
    }
}

extension ChatInteraction: InputContextInteraction {
    public func launchMediaSendFlight(_ view: LoomView, _ element: Element, _ mediaId: MediaId) {
        guard let mediaSendFlight else { return }
        let rect = view.rect(of: element)
        if let flight = ChatMediaSendFlightSource(view: view, rect: rect, sourceLayer: element.renderObject as? LoomHostLayer, capture: view.snapshotPicture(in: rect)) {
            mediaSendFlight.launch(flight, mediaId: mediaId)
        }
    }
}

extension ChatControllerView {
    public func showTranscriptionAura(context: any AccountContextProtocol) -> ChatVoiceTranscriptionLoom? {
        let loom = ChatVoiceTranscriptionLoom(context: context)
        hideTranscriptionView(animated: false)
        inputView.setTranscribing(true)
        guard let loom else { return nil }
        transcriptionLoom = loom
        loom.show(in: inputView.document)
        loom.updateLayout()
        return loom
    }

    public func showDictationEnhanceLoom(_ loom: ChatDictationEnhanceLoom) -> Bool {
        if let current = dictationEnhanceLoom, current !== loom {
            current.remove(animated: false)
        }
        dictationEnhanceLoom = loom
        loom.show(in: inputView)
        inputView.dictationEnhance = loom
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
}
