import Cocoa
import MessageUtils
import Postbox
import SwiftSignalKit
import TelegramCore

extension ChatCompactMediaItem {
    var historyRowActions: ChatHistoryRowActions {
        .compactMedia(self, message: parent, sending: sending, isFailed: isFailed)
    }
}

extension ChatHistoryRowActions {
    static func resend(_ interaction: ChatInteraction) -> (MessageId) -> Void {
        { [weak interaction] id in
            guard let interaction else { return }
            let account = interaction.interactionContext.account
            ChatMessageResend.resendFailed(id, interaction: interaction, delete: {
                _ = account.postbox.transaction { transaction in
                    transaction.deleteMessages([id], forEachMedia: { _ in })
                }.start()
            })
        }
    }

    static func compactMedia(_ row: ChatHistoryMessageRow, message: Message, sending: Bool = false, isFailed: Bool = false) -> Self {
        let interaction = row.chatInteraction
        return ChatHistoryRowActions(
            stableId: row.stableId,
            timeDifference: row.context.timeDifference,
            isSelectable: row.isSelectable,
            sending: sending,
            isFailed: isFailed,
            resendFailed: resend(interaction),
            reply: { [weak interaction] in
                guard let interaction, interaction.presentation.canReplyInRestrictedMode else { return false }
                interaction.setupReplyMessage(message, .init(messageId: message.id, quote: nil, innerSubject: nil))
                return true
            },
            edit: { [weak interaction] in
                guard let interaction, interaction.presentation.state == .normal || interaction.presentation.state == .editing,
                      canEditMessage(message, chatInteraction: interaction, context: interaction.interactionContext) else { return false }
                interaction.beginEditingMessage(message)
                return true
            },
            forward: { [weak interaction] in
                guard let interaction, interaction.presentation.state != .selecting,
                      canForwardMessage(message, chatInteraction: interaction) else { return false }
                interaction.forwardMessagesObserved([message], analyticsContext: interaction.captureAnalyticsContext(sourcePeerId: message.id.peerId), entry: .rowAction)
                return true
            },
            react: { [weak row] in
                guard let row else { return false }
                return performQuickReaction(for: message, entry: row.entry, interaction: row.chatInteraction)
            },
            menuItems: { [weak row] _, local in row?.menuItems(in: local) ?? .single([]) },
            menuAdditionView: { [weak row] in
                guard let row else { return .single(nil) }
                return reactionMenu(for: message, entry: row.entry, interaction: row.chatInteraction)
            },
            menuSideView: { [weak interaction] in
                guard let interaction else { return .single(nil) }
                return ChatHistoryRowActions.messageSideMenu(message, interaction: interaction)
            },
            menuPresentation: row.menuPresentation
        )
    }
}
