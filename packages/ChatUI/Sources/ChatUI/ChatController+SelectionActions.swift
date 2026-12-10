import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import HiddenChats

extension ChatController {
    func installSelectionActions() {
        let context = self.context
        let chatInteraction = self.chatInteraction
        chatInteraction.withToggledSelectedMessage = { [weak self] f in
            guard let self, !self.chatInteraction.disableSelectAbility else {
                return
            }
            let previous = self.chatInteraction.presentation.selectionState?.selectedIds
            self.chatInteraction.update(f)
            
            if let event = Control.currentInteractionEvent, event.modifierFlags.contains(.shift), self.mode.customChatContents == nil {
                if let selectionState = self.chatInteraction.presentation.selectionState, let lastMessageId = selectionState.lastSelectedId, let previous = previous {
                    if let messageId = selectionState.selectedIds.subtracting(previous).first {
                        let minId = min(lastMessageId.id, messageId.id)
                        let maxId = max(lastMessageId.id, messageId.id)
                        let cloudNamespace = self.mode == .scheduled ? Namespaces.Message.ScheduledCloud : Namespaces.Message.Cloud
                        let localNamespace = self.mode == .scheduled ? Namespaces.Message.ScheduledLocal : Namespaces.Message.Local
                        let threadId = self.chatLocation.threadId
                        let tag = self.locationValue?.tag
                        let hiddenChatsFloor = self.chatInteraction.hiddenChatsFloor
                        let hiddenChatsContext = HiddenChatsContext.context(for: context.account)
                        let selectMessages = context.account.postbox.transaction { transaction -> [Message] in
                            var messages:[Message] = []
                            for id in minId ..< maxId {
                                let cloudId = MessageId(peerId: lastMessageId.peerId, namespace: cloudNamespace, id: id)
                                let localId = MessageId(peerId: lastMessageId.peerId, namespace: localNamespace, id: id)
                                let message = transaction.getMessage(cloudId) ?? transaction.getMessage(localId)
                                if let message = message, chatHistoryContains(message, threadId: threadId, tag: tag), chatHistoryCanSelect(message), hiddenChatsFloor.map({ hiddenChatsContext.isVisibleWithoutHistory(message, floor: $0) }) ?? true {
                                    if minId > maxId {
                                        messages.append(message)
                                    } else {
                                        messages.insert(message, at: 0)
                                    }
                                }
                            }
                            return messages
                        } |> deliverOnMainQueue
                        
                        self.shiftSelectedDisposable.set(selectMessages.start(next: { [weak self] messages in
                            guard let `self` = self, self.chatLocation.threadId == threadId, self.locationValue?.tag == tag else {
                                return
                            }
                            self.chatInteraction.update({ current in
                                let selectedIds = (current.selectionState?.selectedIds ?? Set()).union(messages.map { $0.id })
                                return current.withUpdatedSelectedMessages(selectedIds)
                            })
                        }))
                    }
                }
            }
        }
    }
}
