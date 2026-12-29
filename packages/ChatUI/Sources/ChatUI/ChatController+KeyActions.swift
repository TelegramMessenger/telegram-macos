import LoomUI; import PlatformServices
import TelegramUtils
import LoomCore
import InputDataUI

extension ChatController {
    var isComposerEmpty: Bool { chatInteraction.richTextDraft == nil && chatInteraction.presentation.effectiveInput.inputText.isEmpty }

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

    func chatEscapeKeyAction() -> KeyHandlerResult {
        if genericView.inputView.textView.hasMarkedText { return .invokeNext }

        if let pending = agentSend {
            agentSend = nil
            pending.disposable.dispose()
            pending.glow?.finish()
            return .invoked
        }
        if chatInteraction.filePicks.cancel() { return .invoked }

        let state = chatInteraction.presentation
        let requestEmpty: Value = if case let .contextRequest(_, request) = state.inputContext {
            .bool(request.isEmpty)
        } else {
            .null
        }
        switch ChatModePolicy.output([
            "kind": .string("escape"), "preview": .bool(mode == .preview), "sidebar": .bool(context.bindings.panes?.showsEmoji == true),
            "textSelected": .bool(context.window.focusTarget === selectManager.focus && selectManager.marksText(in: genericView.history)),
            "transcribing": .bool(chatInteraction.voiceTranscription?.isActive == true),
            "themeEditing": .bool(state.interfaceState.themeEditing), "botMenu": .bool(state.botMenu?.revealed == true),
            "reporting": .bool(state.reportMode != nil), "selecting": .bool(state.isSelecting),
            "editing": .bool(state.state == .editing), "requestEmpty": requestEmpty,
            "search": .bool(state.searchMode.inSearch), "recording": .bool(state.recordingState != nil),
            "reply": .bool(state.interfaceState.replyMessageId != nil), "empty": .bool(state.interfaceState.inputState.inputText.isEmpty)
        ])?.asString {
        case "textSelection": selectManager.removeAll()
        case "sidebar":
            if context.bindings.entertainment()?.escapeKeyAction() != .invoked { chatInteraction.toggleSidebar() }
        case "transcription": chatInteraction.voiceTranscription?.perform(.edit)
        case "theme": themeSelector?.handle("cancel")
        case "botMenu": chatInteraction.update { $0.updatingHeader { $0.botMenu?.revealed = false } }
        case "selection": selectManager.removeAll(); toggleSelection()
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
        chatInteraction.presentation.recordingState == nil && page?.asksBeforeLeaving { [weak self] in self?.navigationController?.back(checkHandler: false) } != true
    }

    func leavingQuestion(isReplaced: Bool) -> ((@escaping (Bool) -> Void) -> Void)? {
        let presentation = chatInteraction.presentation, isRecording = presentation.recordingState != nil
        let linkChanged = mode.customChatLink.map { link in
            let current = presentation.effectiveInput
            return link.text.attributes != current.attributes || link.text.inputText != current.inputText
        } ?? false
        guard isRecording || isReplaced && (mode.customChatLink != nil || mode.customChatContents != nil), case let .record(plan)? = ChatModePolicy.output([
            "kind": .string("leave"), "recording": .bool(isRecording),
            "linkChanged": .bool(linkChanged), "historyCount": presentation.historyCount.map(Value.int) ?? .null,
            "contents": mode.customChatContents.map { .string(chatContentsName($0.kind)) } ?? .null
        ]) else { return nil }
        return { [context, chatInteraction] reply in
            LoomAppUI.ask(plan["text"]?.asString ?? L.chat.recordingCancel, title: plan["title"]?.asString ?? appName, ok: plan["ok"]?.asString ?? L.alert.discard,
                          cancel: isRecording ? L.alert.no : nil, for: context.window) { answer in
                reply(answer.ok && (!isRecording || chatInteraction.presentation.recordingState?.discard(from: chatInteraction, closingOtherModals: true) != nil))
            }
        }
    }

    private func extendSelectionWithShift(forward: Bool) -> Bool {
        guard let event = Platform.current.input.currentEvent, event.modifiers.contains(.shift),
              window?.focusTarget === selectManager.focus, !selectManager.isEmpty else { return false }
        return selectManager.extendCharacterSelection(forward: forward)
    }

    public func arrowKeyAction(forward: Bool) -> KeyHandlerResult {
        if let window, LoomModals.has(in: window) { return .invokeNext }
        if extendSelectionWithShift(forward: forward) { return .invoked }
        let state = chatInteraction.presentation
        switch ChatModePolicy.output([
            "kind": .string("arrow"), "forward": .bool(forward),
            "search": .bool(state.searchMode.inSearch), "empty": .bool(isComposerEmpty)
        ])?.asString {
        case "profile":
            chatInteraction.openInfo(chatInteraction.peerId, false, nil, nil)
            return .invoked
        case "next": return .invokeNext
        default: return .rejected
        }
    }
}
