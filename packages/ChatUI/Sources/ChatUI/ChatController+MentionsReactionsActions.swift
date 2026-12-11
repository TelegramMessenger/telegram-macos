import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramContext

extension ChatController {
    func installMentionsReactionsActions(chatLocation: @escaping () -> ChatLocation) {
        let context = self.context
        let chatInteraction = self.chatInteraction
        let peerId: PeerId = self.chatInteraction.peerId
        chatInteraction.mentionPressed = { [weak self] in
            guard let self else { return }
            self.cancelMessageFocus()
            let requestId = self.messageFocusRequestId
            let chatLocation = self.chatLocation
            let locationTag = self.locationValue?.tag
            let signal = context.engine.messages.earliestUnseenPersonalMentionMessage(peerId: peerId, threadId: chatLocation.threadId)
            self.navigationActionDisposable.set((signal |> deliverOnMainQueue).start(next: { [weak self] result in
                guard let self, self.messageFocusRequestId == requestId,
                      self.chatLocation == chatLocation, self.locationValue?.tag == locationTag else { return }
                switch result {
                case .loading:
                    break
                case .result(let messageId):
                    if let messageId {
                        self.chatInteraction.focusMessageId(nil, .init(messageId: messageId, string: nil), .CenterEmpty)
                    }
                }
            }))
        }

        chatInteraction.clearMentions = { [weak self] in
            guard let `self` = self else {return}
            self.cancelMessageFocus()
            _ = clearPeerUnseenPersonalMessagesInteractively(account: context.account, peerId: self.chatInteraction.peerId, threadId: chatLocation().threadId).start()
        }

        chatInteraction.clearReactions = { [weak self] in
            guard let `self` = self else {return}
            self.cancelMessageFocus()
            _ = clearPeerUnseenReactionsAndPollVotesInteractively(account: context.account, peerId: self.chatInteraction.peerId, threadId: chatLocation().threadId).start()
        }

        chatInteraction.reactionPressed = { [weak self] in
            guard let self else { return }
            self.cancelMessageFocus()
            let requestId = self.messageFocusRequestId
            let chatLocation = self.chatLocation
            let locationTag = self.locationValue?.tag
            let signal = context.engine.messages.earliestUnseenPersonalReactionMessage(peerId: self.chatInteraction.peerId, threadId: chatLocation.threadId)
            self.navigationActionDisposable.set((signal |> deliverOnMainQueue).start(next: { [weak self] result in
                guard let self, self.messageFocusRequestId == requestId,
                      self.chatLocation == chatLocation, self.locationValue?.tag == locationTag else { return }
                switch result {
                case .loading:
                    break
                case .result(let messageId):
                    if let messageId {
                        self.chatInteraction.focusMessageId(nil, .init(messageId: messageId, string: nil), .CenterEmpty)
                    }
                }
            }))
        }
    }
}
