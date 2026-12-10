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


    func chatEscapeKeyAction() -> KeyHandlerResult {
        
//
//        if context.closeFolderFirst {
//            return .rejected
//        }
        
        if genericView.inputView.textView.inputView.hasMarkedText() {
            return .invokeNext
        }

        if let pending = agentSend {
            agentSend = nil
            pending.disposable.dispose()
            pending.glow?.finish()
            return .invoked
        }

        if ChatInputUIHooks.shared.isEntertainmentSidebarVisible(context.window) {
            chatInteraction.toggleSidebar()
            return .invoked
        }
        
        if let transcription = chatInteraction.voiceTranscription, transcription.isActive {
            transcription.perform(.edit)
            return .invoked
        }

        if chatInteraction.presentation.interfaceState.themeEditing {
            self.themeSelector?.handle("cancel")
            return .invoked
        }
        
        var result:KeyHandlerResult = .rejected
        if chatInteraction.presentation.botMenu?.revealed == true {
            self.chatInteraction.update({
                $0.updateBotMenu({ current in
                    var current = current
                    current?.revealed = false
                    return current
                })
            })
            result = .invoked
        } else if chatInteraction.presentation.reportMode != nil {
            self.changeState()
            result = .invoked
        } else if chatInteraction.presentation.isSelecting {
            self.changeState()
            result = .invoked
        } else if chatInteraction.presentation.state == .editing {
            chatInteraction.cancelEditing(userInitiated: true)
            result = .invoked
        } else if case let .contextRequest(_, request) = chatInteraction.presentation.inputContext {
            if request.isEmpty {
                chatInteraction.clearInput()
            } else {
                chatInteraction.clearContextQuery()
            }
            result = .invoked
        } else if chatInteraction.presentation.searchMode.inSearch {
            chatInteraction.update({$0.updatedSearchMode(.init(inSearch: false))})
            result = .invoked
        } else if let recordingState = chatInteraction.presentation.recordingState {
            recordingState.discard(from: chatInteraction)
            return .invoked
        } else if chatInteraction.presentation.interfaceState.replyMessageId != nil {
            if chatInteraction.presentation.interfaceState.inputState.inputText.isEmpty {
                chatInteraction.update({$0.updatedInterfaceState({$0.withUpdatedReplyMessageId(nil)})})
                return .invoked
            }
        }
        
        return result
    }

    func chatInvokeNavigationBack() -> Bool {
        let presentation = self.chatInteraction.presentation
        let context = self.context
        
        if presentation.recordingState != nil {
            return false
        }
        
        switch mode {
        case .customLink(let contents):
            let current = presentation.effectiveInput
            if contents.text.attributes != current.attributes || contents.text.inputText != current.inputText {
                verifyAlert(for: context.window, information: L.chat.alertUnsaved, ok: L.chat.alertUnsavedReset, successHandler: { [weak self] _ in
                    self?.navigationController?.invokeBack(checkLock: false)
                })
                return false
            }
        case let .customChatContents(contents):
            if presentation.historyCount == 0 {
                let title: String
                let info: String
                switch contents.kind {
                case .greetingMessageInput:
                    title = L.quickReply.chatRemoveGreetingMessageTitle
                    info = L.quickReply.chatRemoveGreetingMessageTitle
                case .awayMessageInput:
                    title = L.quickReply.chatRemoveAwayMessageTitle
                    info = L.quickReply.chatRemoveAwayMessageText
                case .quickReplyMessageInput:
                    title = L.quickReply.chatRemoveGenericTitle
                    info = L.quickReply.chatRemoveGenericText
                case .welcomeMessages:
                    return true
                case .searchHashtag:
                    return true
                case .htmlDemo, .aiAssistant:
                    return true
                }
                verifyAlert(for: context.window, header: title, information: info, ok: L.quickReply.chatRemoveGenericDeleteAction, successHandler: { [weak self] _ in
                    self?.navigationController?.invokeBack(checkLock: false)
                })
                return false
            }
        default:
            break
        }
        return true
    }

    func chatNextKeyAction() -> KeyHandlerResult {
        
        if let window = window, hasModals(window) {
            return .invokeNext
        }
        
        if let event = Control.currentInteractionEvent, event.modifierFlags.contains(.shift), window?.firstResponder === selectManager {
            if !selectManager.isEmpty {
                let result = selectManager.selectNextChar()
                if result {
                    return .invoked
                }
            }
        }
        
        if !self.chatInteraction.presentation.searchMode.inSearch && chatInteraction.presentation.effectiveInput.inputText.isEmpty {
            chatInteraction.openInfo(chatInteraction.peerId, false, nil, nil)
            return .invoked
        }
        return .rejected
    }

    func chatBackKeyAction() -> KeyHandlerResult {
        
        if let window = window, hasModals(window) {
            return .invokeNext
        }
        if let event = Control.currentInteractionEvent, event.modifierFlags.contains(.shift), window?.firstResponder === selectManager {
            if !selectManager.isEmpty {
                let result = selectManager.selectPrevChar()
                if result {
                    return .invoked
                }
            }
        }
        
        return !self.chatInteraction.presentation.searchMode.inSearch && self.chatInteraction.presentation.effectiveInput.inputText.isEmpty ? .rejected : .invokeNext
    }
}

extension ChatController: NavigationBackBehavior {
    public var commandBackKeyPassThrough: Bool { false }

    public var swipeBackUsesDistanceThreshold: Bool {
        mode == .history && context.layout == .single
    }
}
