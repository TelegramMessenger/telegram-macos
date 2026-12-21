import LoomAppKit
import TelegramUtils
import LoomCore
import InputDataUI

extension ChatController {
    func startRecordingShortcut() -> KeyHandlerResult {
        if let transcription = chatInteraction.voiceTranscription, transcription.isActive {
            transcription.perform(.edit)
            return .invoked
        }
        let presentation = chatInteraction.presentation
        let canDictate = ChatVoiceTranscription.isLiveDictationEnabled
            && chatInteraction.voiceTranscription != nil
            && presentation.state == .normal
            && presentation.recordingState == nil
            && chatInteraction.richTextDraft == nil
        let dictate: Bool
        switch mode.customChatContents?.prefersDictation == true ? ChatDictationShortcut.dictate : ChatDictationShortcut.current {
        case .automatic:
            dictate = canDictate && !presentation.effectiveInput.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .dictate:
            dictate = canDictate
        case .record:
            dictate = false
        }
        chatInteraction.startRecording(locked: true, dictate: dictate, via: .shortcut)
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
        LoomAppUI.ask(L.chat.recordingCancel, ok: L.alert.discard, cancel: L.alert.no, for: context.window) { [weak self] answer in
            self?.isConfirmingDiscardRecording = false
            guard answer.ok, let self, let recordingState = self.chatInteraction.presentation.recordingState else {
                return
            }
            recordingState.discard(from: self.chatInteraction, closingOtherModals: true)
            confirmed()
        }

        return false
    }


    func chatEscapeKeyAction() -> KeyHandlerResult {
        if genericView.inputView.textView.hasMarkedText {
            return .invokeNext
        }

        if let pending = agentSend {
            agentSend = nil
            pending.disposable.dispose()
            pending.glow?.finish()
            return .invoked
        }

        let state = chatInteraction.presentation
        let requestEmpty: Value
        if case let .contextRequest(_, request) = state.inputContext {
            requestEmpty = .bool(request.isEmpty)
        } else {
            requestEmpty = .null
        }
        switch ChatModePolicy.output([
            "kind": .string("escape"), "sidebar": .bool(ChatInputUIHooks.shared.isEntertainmentSidebarVisible(context.window)),
            "transcribing": .bool(chatInteraction.voiceTranscription?.isActive == true),
            "themeEditing": .bool(state.interfaceState.themeEditing), "botMenu": .bool(state.botMenu?.revealed == true),
            "reporting": .bool(state.reportMode != nil), "selecting": .bool(state.isSelecting),
            "editing": .bool(state.state == .editing), "requestEmpty": requestEmpty,
            "search": .bool(state.searchMode.inSearch), "recording": .bool(state.recordingState != nil),
            "reply": .bool(state.interfaceState.replyMessageId != nil), "empty": .bool(state.interfaceState.inputState.inputText.isEmpty)
        ])?.asString {
        case "sidebar": chatInteraction.toggleSidebar()
        case "transcription": chatInteraction.voiceTranscription?.perform(.edit)
        case "theme": themeSelector?.handle("cancel")
        case "botMenu":
            chatInteraction.update { $0.updateBotMenu { menu in
                var menu = menu
                menu?.revealed = false
                return menu
            } }
        case "selection": toggleSelection()
        case "edit": chatInteraction.cancelEditing(userInitiated: true)
        case "clearInput": chatInteraction.clearInput()
        case "clearQuery": chatInteraction.clearContextQuery()
        case "search": chatInteraction.update { $0.updatedSearchMode(.init(inSearch: false)) }
        case "recording": state.recordingState?.discard(from: chatInteraction)
        case "reply": chatInteraction.update { $0.updatedInterfaceState { $0.withUpdatedReplyMessageId(nil) } }
        default: return .rejected
        }
        return .invoked
    }

    public func invokeNavigationBack() -> Bool {
        let presentation = chatInteraction.presentation
        let linkChanged = mode.customChatLink.map { link in
            let current = presentation.effectiveInput
            return link.text.attributes != current.attributes || link.text.inputText != current.inputText
        } ?? false
        guard let result = ChatModePolicy.output([
            "kind": .string("leave"), "recording": .bool(presentation.recordingState != nil),
            "linkChanged": .bool(linkChanged), "historyCount": presentation.historyCount.map(Value.int) ?? .null,
            "contents": mode.customChatContents.map { .string(chatContentsName($0.kind)) } ?? .null
        ]) else { return false }
        guard case let .record(plan) = result else { return true }
        guard let text = plan["text"]?.asString, let ok = plan["ok"]?.asString else { return false }
        LoomAppUI.ask(text, title: plan["title"]?.asString ?? appName, ok: ok, for: context.window) { [weak self] answer in
            if answer.ok { self?.navigationController?.back(checkHandler: false) }
        }
        return false
    }

    private func extendSelectionWithShift(forward: Bool) -> Bool {
        guard let event = Platform.current.input.nativeEvent, event.modifierFlags.contains(.shift),
              window?.firstResponder === selectManager, !selectManager.isEmpty else { return false }
        return selectManager.extendCharacterSelection(forward: forward)
    }

    public func arrowKeyAction(forward: Bool) -> KeyHandlerResult {
        if let window, LoomModals.has(in: window) { return .invokeNext }
        if extendSelectionWithShift(forward: forward) { return .invoked }
        let state = chatInteraction.presentation
        switch ChatModePolicy.output([
            "kind": .string("arrow"), "forward": .bool(forward),
            "search": .bool(state.searchMode.inSearch), "empty": .bool(state.effectiveInput.inputText.isEmpty)
        ])?.asString {
        case "profile":
            chatInteraction.openInfo(chatInteraction.peerId, false, nil, nil)
            return .invoked
        case "next": return .invokeNext
        default: return .rejected
        }
    }
}
