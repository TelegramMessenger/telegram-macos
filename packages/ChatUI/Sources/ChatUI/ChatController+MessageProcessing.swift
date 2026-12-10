import TelegramCore
import Postbox

extension ChatController {
    func installMessageProcessing(clientId: Int32) {
        let context = self.context
        self.messageProcessingManager.process = { messageIds in
            #if DEBUG
            if ChatReadOnlyLab.isEnabled {
                return
            }
            #endif
            context.account.viewTracker.updateViewCountForMessageIds(messageIds: messageIds.filter({$0.namespace == Namespaces.Message.Cloud}), clientId: clientId)
        }
        self.factCheckProcessingManager.process = { messageIds in
            _ = context.engine.messages.getMessagesFactCheck(messageIds: Array(messageIds)).startStandalone()
        }
        
        self.extendedMediaProcessingManager.process = { messageIds in
            context.account.viewTracker.updatedExtendedMediaForMessageIds(messageIds: messageIds)
        }

        self.unsupportedMessageProcessingManager.process = { [weak self] messageIds in
            let msgIds = messageIds.filter { $0.namespace == Namespaces.Message.Cloud }.map { MessageAndThreadId(messageId: $0, threadId: self?.chatLocation.threadId) }
            context.account.viewTracker.updateUnsupportedMediaForMessageIds(messageIds: Set(msgIds) )
        }
        self.messageMentionProcessingManager.process = { [weak self] messageIds in
            guard let self else { return }
            let messageIds = self.visibleMessageIdsForReading(messageIds)
            if !messageIds.isEmpty {
                context.account.viewTracker.updateMarkMentionsSeenForMessageIds(messageIds: messageIds)
            }
        }
        self.messageReactionsMentionProcessingManager.process = { [weak self] messageIds in
            guard let self else { return }
            let messageIds = self.visibleMessageIdsForReading(messageIds)
            if !messageIds.isEmpty {
                self.playUnseenReactions(messageIds, checkUnseen: true)
                context.account.viewTracker.updateMarkReactionsAndVotesSeenForMessageIds(messageIds: messageIds)
            }
        }
        self.refreshStoriesProcessingManager.process = { [weak self] messageIds in
            self?.context.account.viewTracker.refreshStoriesForMessageIds(messageIds: messageIds)
        }
        self.refreshMediaProcessingManager.process = { [weak self] messageIds in
            self?.context.account.viewTracker.refreshSecretMediaMediaForMessageIds(messageIds: messageIds)
        }
        self.seenLiveLocationProcessingManager.process = { [weak self] messageIds in
            self?.context.account.viewTracker.updateSeenLiveLocationForMessageIds(messageIds: messageIds)
        }


        self.reactionsMessageProcessingManager.process = { messageIds in
            context.account.viewTracker.updateReactionsForMessageIds(messageIds: messageIds.filter({$0.namespace == Namespaces.Message.Cloud}))
        }
    }
}
