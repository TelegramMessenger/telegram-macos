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
            guard let `self` = self else { return }
            
            switch self.mode {
            case .scheduled, .pinned, .preview:
                return
            default:
                break
            }
            
            if let peer = self.chatInteraction.presentation.mainPeer {
                let threadInfo = self.chatInteraction.presentation.threadInfo
                let composerIsOpen = self.chatInteraction.presentation.textRestriction != nil && self.chatInteraction.presentation.state == .normal
                if let subject = subject, !composerIsOpen, !peer.canSendMessage(self.mode.isThreadMode, threadData: threadInfo, cachedData: self.chatInteraction.presentation.cachedData) {
                    self.chatInteraction.replyToAnother(subject, false)
                    return
                }
            }
            
            
            self.chatInteraction.focusInputField()
            self.cancel(.reply)
            let replyMessage = message.flatMap { $0.id == subject?.messageId ? $0 : nil }
            self.chatInteraction.update({ current in
                var current = current.updatedInterfaceState({ $0.withUpdatedReplyMessageId(subject).withUpdatedReplyMessage(replyMessage) })
                if subject?.messageId == current.keyboardButtonsMessage?.replyAttribute?.messageId {
                    current = current.updatedInterfaceState({ $0.withUpdatedDismissedForceReplyId(subject?.messageId) })
                }
                return current
            })
            guard let subject, replyMessage == nil else { return }
            let message = context.engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: subject.messageId))
            self.run(.reply, (message |> deliverOnMainQueue).start(next: { [weak self] result in
                self?.chatInteraction.update({ current in
                    guard current.interfaceState.replyMessageId == subject else { return current }
                    return current.updatedInterfaceState({ $0.withUpdatedReplyMessage(result?._asMessage()) })
                })
            }))
            
            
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
                if !message.flags.contains(.Incoming), abs(Int32(Date().timeIntervalSince1970) - message.timestamp) < 120 {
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
