import Foundation
import LoomCore; import LoomUI; import PlatformServices; import TelegramTheme
import TelegramCore
import SwiftSignalKit
import InputDataUI

extension ChatController {
    func installHistoryInteractions() {
        let context = self.context
        let chatInteraction = self.chatInteraction
        let mode = self.mode
        chatInteraction.setupReplyMessage = { [weak self] message, subject in
            guard let self else { return }
            switch self.mode {
            case .scheduled, .pinned, .preview: return
            default: break
            }
            let state = self.chatInteraction.presentation, composerIsOpen = state.textRestriction != nil && state.state == .normal
            if let subject, let peer = state.mainPeer, !composerIsOpen, !peer.canSendMessage(self.mode.isThreadMode, threadData: state.threadInfo, cachedData: state.cachedData) {
                return self.chatInteraction.replyToAnother(subject, false)
            }
            self.chatInteraction.focusInputField()
            self.chatInteraction.update { current in
                let isForced = subject?.messageId == current.keyboardButtonsMessage?.replyAttribute?.messageId
                return current.updatedInterfaceState {
                    let next = $0.withUpdatedReplyMessageId(subject).withUpdatedDismissedForceReplyId(isForced ? subject?.messageId : $0.dismissedForceReplyId)
                    return message?.id == subject?.messageId ? next.withUpdatedReplyMessage(message) : next
                }
            }
        }

        installRecordingActions()

        if #available(macOS 10.15, *) {
            chatInteraction.walletTransferAnimation = ChatWalletTransferAnimation(chatInteraction: chatInteraction, tableView: genericView.history)
        }

        chatInteraction.voiceSendFlight = ChatVoiceSendFlight(tableView: genericView.history)

        chatInteraction.voiceTranscription = ChatVoiceTranscription(chatInteraction: chatInteraction, panelHost: genericView)

        self.textSendFlight = ChatTextSendFlight(view: genericView)

        genericView.launchChipFlight = { [weak self] source in
            self?.textSendFlight?.launchChip(source)
        }

        let model = genericView.history
        model.positionBridge.onLoadWindow = { [weak self] target in
            self?.loadPositionWindow(target) ?? false
        }
        let isAssistant = mode.customChatContents?.kind.isAIAssistant == true
        if isAssistant {
            model.instantRowGeometry = true
            model.liftsSentPrompts = true
        }
        if isAssistant || (mode.customChatContents == nil && (mode == .history || (mode.threadMode != nil && !mode.isSavedMessagesThread))) {
            model.promptRole = { item in
                guard let item = item as? ChatHistoryMessageRow, let message = item.message else { return .other }
                if !isAssistant, message.attributes.contains(where: { ($0 as? TypingDraftMessageAttribute)?.isStopped == false }) {
                    return .liveDraft
                }
                let isPrompt = isAssistant ? abs(Int(context.timestamp) - Int(message.timestamp)) < 120 : message.id.namespace == Namespaces.Message.Cloud
                return !message.flags.contains(.Incoming) && isPrompt ? .prompt : .message
            }
        }

        chatInteraction.mediaSendFlight = ChatMediaSendFlight(view: genericView, canLaunch: { [weak self] in
            guard let self, !self.isCaptureProtected else {
                return false
            }
            switch self.mode {
            case .history, .thread:
                return self.historyState.isDownOfHistory
            default:
                return false
            }
        })

        chatInteraction.messageProgress = { [weak self] id in
            self?.genericView.loomHistoryList.list.messageProgress(id)
        }

        installForwardingActions()
    }
}
