import Foundation
import ChatCore
import ChatInputPanel
import LoomCore
import LoomUI
import Postbox
import TelegramContext

private let installChatInputPanelHooksOnce: Void = {
    ChatInputPanelHooks.showRichTextEditor = { chatInteraction, seed, morphRegion in
        guard #available(macOS 12, *) else { return }
        showRichTextEditor(chatInteraction: chatInteraction, seed: seed, morphRegion: morphRegion)
    }
    ChatInputPanelHooks.makeRichDraftPreview = {
        if #available(macOS 12, *) { return ChatRichDraftEditorMount() }
        return ChatReadOnlyRichDraftMount()
    }
}()

func installChatInputPanelHooksIfNeeded() {
    _ = installChatInputPanelHooksOnce
}

extension ChatInteraction {
    func launchMediaSendFlight(_ view: LoomView, _ element: Element, _ mediaId: MediaId) {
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
