import Cocoa
import TGUIKit
import AlertsUI
import ChatModeTypes
import InAppSettings
import Localization
import TelegramContext

extension ChatController {
    func startRecordingShortcut() -> KeyHandlerResult {
        if let transcription = chatInteraction.voiceTranscription, transcription.isActive {
            pendingDictation = false
            transcription.perform(.edit)
            return .invoked
        }
        let presentation = chatInteraction.presentation
        let canDictate = ChatVoiceTranscription.isLiveDictationSupported
            && chatInteraction.voiceTranscription != nil
            && presentation.state == .normal
            && presentation.recordingState == nil
            && chatInteraction.richTextDraft == nil
        switch mode.customChatContents?.prefersDictation == true ? ChatDictationShortcut.dictate : ChatDictationShortcut.current {
        case .automatic:
            pendingDictation = canDictate && !presentation.effectiveInput.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .dictate:
            pendingDictation = canDictate
        case .record:
            pendingDictation = false
        }
        chatInteraction.startRecordingObserved(true, nil, via: .shortcut)
        return .invoked
    }

    public func confirmDiscardRecordingIfNeeded(confirmed: @escaping () -> Void) -> Bool {
        guard chatInteraction.presentation.recordingState != nil else {
            return true
        }
        guard !isConfirmingDiscardRecording else {
            return false
        }
        isConfirmingDiscardRecording = true
        verifyAlert_button(for: context.window, information: L.chat.recordingCancel, ok: L.alert.discard, cancel: L.alert.no, successHandler: { [weak self] _ in
            self?.isConfirmingDiscardRecording = false
            guard let self, let recordingState = self.chatInteraction.presentation.recordingState else {
                return
            }
            recordingState.discard(from: self.chatInteraction, closingOtherModals: true)
            confirmed()
        }, cancelHandler: { [weak self] in
            self?.isConfirmingDiscardRecording = false
        }, onDeinit: { [weak self] in
            self?.isConfirmingDiscardRecording = false
        })
        return false
    }

}

extension ChatController: NavigationBackBehavior {
    public var commandBackKeyPassThrough: Bool { false }

    public var swipeBackUsesDistanceThreshold: Bool {
        mode == .history && context.layout == .single
    }
}
