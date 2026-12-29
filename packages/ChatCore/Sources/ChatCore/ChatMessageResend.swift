import InputDataUI
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend
import TelegramUtils

private extension TelegramEngine {
    func failedMessage(_ id: EngineMessage.Id) -> Signal<(String?, EngineRawPeer?)?, NoError> {
        combineLatest(messages.failedMessageGroup(id: id), data.get(EngineData.Item.Peer.Peer(id: id.peerId))) |> map { group, peer -> (String?, EngineRawPeer?)? in
            guard !group.isEmpty else { return nil }
            let code = group.first(where: { $0.id == id })?.attributes.lazy.compactMap {
                ($0 as? OutgoingMessageInfoAttribute)?.sendErrorCode
            }.first
            return (code, peer?._asPeer())
        }
    }
}

extension ChatInteraction {
    public func resendFailed(_ id: EngineMessage.Id) {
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
                    _ = engine.loomWriteFailedAlbum(id, delete: true).start()
                    return
                }
                _ = (engine.loomWriteFailedAlbum(id, delete: false) |> deliverOnMainQueue).start(next: { ids in
                    guard !ids.isEmpty else { return }
                    confirmChatPaidMessages(self, count: ids.count, alwaysAsk: true, analyticsContext: self.captureAnalyticsContext(), invoke: {
                        _ = resendMessages(account: engine.account, messageIds: ids).start()
                    })
                })
            }
        })
    }
}
