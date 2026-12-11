import Cocoa
import AlertsUI
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramUtils

enum ChatMessageResend {
    static func failedAlbumMessageIds(_ messageId: MessageId, transaction: Transaction) -> [MessageId] {
        guard let message = transaction.getMessage(messageId), message.flags.contains(.Failed) else {
            return []
        }
        let group = message.groupingKey != nil ? transaction.getMessageGroup(messageId) ?? [message] : [message]
        return group.filter { $0.flags.contains(.Failed) }.map(\.id)
    }

    static func resendFailed(_ messageId: MessageId, interaction chatInteraction: ChatInteraction) {
        if Namespaces.Message.allWelcomeMessages.contains(messageId.namespace) || Namespaces.Message.allEphemeral.contains(messageId.namespace) {
            let _ = chatInteraction.interactionContext.engine.messages.retryEphemeralOutgoingMessage(messageId: messageId).startStandalone()
            return
        }
        let signal = chatInteraction.interactionContext.account.postbox.transaction { transaction -> ([MessageId], String?, Peer?) in
            let group = transaction.getMessageFailedGroup(messageId) ?? []
            let code = group.first(where: { $0.id == messageId })?.attributes.lazy.compactMap {
                ($0 as? OutgoingMessageInfoAttribute)?.sendErrorCode
            }.first
            return (group.map(\.id), code, transaction.getPeer(messageId.peerId))
        } |> deliverOnMainQueue

        
        _ = signal.start(next: { [weak chatInteraction] ids, code, peer in
            guard let chatInteraction else {
                return
            }
            let context = chatInteraction.interactionContext
            if !ids.isEmpty {
                let failure = code.map { ChatSendFailure(code: $0, peer: peer) }
                if let failure, !failure.allowsRetry {
                    verifyAlert_button(for: context.window, header: L.alert.sendErrorHeader, information: failure.text, ok: L.alert.sendErrorDelete, successHandler: { _ in
                        let _ = context.account.postbox.transaction { transaction in
                            let ids = Self.failedAlbumMessageIds(messageId, transaction: transaction)
                            transaction.deleteMessages(ids, forEachMedia: { _ in })
                        }.start()
                    })
                    return
                }
                
                verifyAlert_button(for: context.window, header: L.alert.sendErrorHeader, information: failure?.text ?? L.alert.sendErrorText, ok: L.alert.sendErrorResend, option: L.alert.sendErrorDelete, successHandler: { result in
                    let resend: ([MessageId]) -> Void = { messages in
                        confirmChatPaidMessages(chatInteraction, count: messages.count, alwaysAsk: true, analyticsContext: chatInteraction.captureAnalyticsContext(), invoke: {
                            _ = resendMessages(account: context.account, messageIds: messages).start()
                        })
                    }
                    switch result {
                    case .basic:
                        let failed = context.account.postbox.transaction { transaction in
                            return Self.failedAlbumMessageIds(messageId, transaction: transaction)
                        } |> deliverOnMainQueue
                        _ = failed.start(next: { ids in
                            if !ids.isEmpty {
                                resend(ids)
                            }
                        })
                    case .thrid:
                        let _ = context.account.postbox.transaction { transaction in
                            let ids = Self.failedAlbumMessageIds(messageId, transaction: transaction)
                            transaction.deleteMessages(ids, forEachMedia: { _ in })
                        }.start()
                    }
                })
                
            }
        })
    }
}
