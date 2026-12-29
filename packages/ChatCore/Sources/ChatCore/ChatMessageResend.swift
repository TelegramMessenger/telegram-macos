import InputDataUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramUtils

private extension TelegramEngine {
    func failedMessage(_ id: MessageId) -> Signal<(String?, Peer?)?, NoError> {
        account.postbox.transaction { transaction -> (String?, Peer?)? in
            guard let group = transaction.getMessageFailedGroup(id), !group.isEmpty else { return nil }
            let code = group.first(where: { $0.id == id })?.attributes.lazy.compactMap {
                ($0 as? OutgoingMessageInfoAttribute)?.sendErrorCode
            }.first
            return (code, transaction.getPeer(id.peerId))
        }
    }

    func failedAlbum(_ id: MessageId, delete: Bool) -> Signal<[MessageId], NoError> {
        account.postbox.transaction { transaction in
            guard let message = transaction.getMessage(id), message.flags.contains(.Failed) else { return [] }
            let group = message.groupingKey == nil ? [message] : transaction.getMessageGroup(id) ?? [message]
            let ids = group.filter { $0.flags.contains(.Failed) }.map(\.id)
            if delete { transaction.deleteMessages(ids, forEachMedia: { _ in }) }
            return ids
        }
    }
}

extension ChatInteraction {
    public func resendFailed(_ id: MessageId) {
        let engine = interactionContext.engine
        if Namespaces.Message.allWelcomeMessages.contains(id.namespace) || Namespaces.Message.allEphemeral.contains(id.namespace) {
            _ = engine.messages.retryEphemeralOutgoingMessage(messageId: id).startStandalone()
            return
        }
        _ = (engine.failedMessage(id) |> deliverOnMainQueue).start(next: { [weak self] result in
            guard let self, let (code, peer) = result else { return }
            let spec = ChatSendFailure.spec(code: code, peer: peer.map { ($0.isChannel, $0.compactDisplayTitle) }, resend: true)
            let retry = spec?["retry"]?.isTruthy != false
            LoomAppUI.ask(spec?["text"]?.asString ?? "", title: spec?["title"]?.asString, ok: spec?["ok"]?.asString,
                          third: retry ? spec?["third"]?.asString : nil, for: self.interactionContext.window) { answer in
                guard answer.ok else { return }
                if !retry || answer.third {
                    _ = engine.failedAlbum(id, delete: true).start()
                    return
                }
                _ = (engine.failedAlbum(id, delete: false) |> deliverOnMainQueue).start(next: { ids in
                    guard !ids.isEmpty else { return }
                    confirmChatPaidMessages(self, count: ids.count, alwaysAsk: true, analyticsContext: self.captureAnalyticsContext(), invoke: {
                        _ = resendMessages(account: engine.account, messageIds: ids).start()
                    })
                })
            }
        })
    }
}
