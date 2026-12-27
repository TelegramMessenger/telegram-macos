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
        if mode.customChatContents?.kind.isAIAssistant == true {
            model.instantRowGeometry = true
            model.liftsSentPrompts = true
            model.promptRole = { item in
                guard let item = item as? ChatHistoryMessageRow, let message = item.message else {
                    return .other
                }
                if !message.flags.contains(.Incoming), abs(Int(context.timestamp) - Int(message.timestamp)) < 120 {
                    return .prompt
                }
                return .message
            }
        } else if mode.customChatContents == nil, mode == .history || (mode.threadMode != nil && !mode.isSavedMessagesThread) {
            model.promptRole = { item in
                guard let item = item as? ChatHistoryMessageRow, let message = item.message else {
                    return .other
                }
                if message.attributes.contains(where: { ($0 as? TypingDraftMessageAttribute)?.isStopped == false }) {
                    return .liveDraft
                }
                if !message.flags.contains(.Incoming), message.id.namespace == Namespaces.Message.Cloud {
                    return .prompt
                }
                return .message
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

        chatInteraction.reportMessages = { [weak self] value, ids in
            LoomScreens.open("report.details", context: context, state: ["comment": .string(value.comment)], presentation: .modal, onResult: { [weak self] result in
                guard let self, let comment = result.asString else { return }
                let request = context.engine.peers.reportPeerMessages(messageIds: ids, reason: value.reason, message: comment)
                let waiting = ids.count == 1 ? self.chatInteraction.messageWait(request, on: ids[0]) : pendingToast(request, for: context.window)
                _ = waiting?.start(completed: { [weak self] in
                    LoomAppUI.toast(L.peerInfo.channelReported, for: context.window)
                    self?.toggleSelection()
                })
            })
        }

        chatInteraction.messageProgress = { [weak self] id in
            self?.genericView.loomHistoryList.list.messageProgress(id)
        }

        installForwardingActions()
    }
}
