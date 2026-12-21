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
            self?.focusEarliestUnseen { threadId in
                context.engine.messages.earliestUnseenPersonalMentionMessage(peerId: peerId, threadId: threadId)
            }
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
            self.focusEarliestUnseen { threadId in
                context.engine.messages.earliestUnseenPersonalReactionMessage(peerId: self.chatInteraction.peerId, threadId: threadId)
            }
        }

        chatInteraction.pollVotePressed = { [weak self] in
            guard let self else { return }
            self.focusEarliestUnseen { threadId in
                context.engine.messages.earliestUnseenPollVoteMessage(peerId: self.chatInteraction.peerId, threadId: threadId)
            }
        }
    }

    private func focusEarliestUnseen(_ request: (Int64?) -> Signal<EarliestUnseenPersonalMentionMessageResult, NoError>) {
        cancelMessageFocus()
        let requestId = messageFocusRequestId
        let chatLocation = self.chatLocation
        let locationTag = locationValue?.tag
        let signal = request(chatLocation.threadId)
        navigationActionDisposable.set((signal |> deliverOnMainQueue).start(next: { [weak self] result in
            guard let self, self.messageFocusRequestId == requestId,
                  self.chatLocation == chatLocation, self.locationValue?.tag == locationTag,
                  case let .result(messageId?) = result else { return }
            self.chatInteraction.focusMessageId(nil, .init(messageId: messageId, string: nil), .CenterEmpty)
        }))
    }
}
