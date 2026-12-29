import InputDataUI
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

public func clearHistory(context: any AccountContextProtocol, peer: EnginePeer, mainPeer: EnginePeer, canDeleteForAll: Bool? = nil, useLoomCaption: Bool = false) {
    let model = peer._asPeer(), main = mainPeer._asPeer()
    var thirdTitle: String? = nil
    var canRemoveGlobally: Bool = canDeleteForAll ?? false
    if peer.id.namespace == Namespaces.Peer.CloudUser && peer.id != context.account.peerId && !model.isBot, context.limitConfiguration.maxMessageRevokeIntervalInPrivateChats == LimitsConfiguration.timeIntervalForever {
        canRemoveGlobally = true
    }
    if canRemoveGlobally, !model.clearsHistoryForEveryone {
        thirdTitle = (model as? TelegramUser).map { L.chat.messageDeleteForMeAndPerson($0.displayTitle) } ?? L.chat.messageDeleteForAll
    }

    let information = model.clearsHistoryForEveryone ? L.peerInfo.confirmClearHistoryChannel(model.displayTitle) : main.isUser || main.isSecretChat ? peer.id == context.peerId ? L.peerInfo.confirmClearHistorySavedMesssages : canRemoveGlobally || peer.id.namespace == Namespaces.Peer.SecretChat ? L.peerInfo.confirmClearHistoryUserBothSides : L.peerInfo.confirmClearHistoryUser : L.peerInfo.confirmClearHistoryGroup

    LoomAppUI.ask(information, ok: L.peerInfo.confirmClear, option: thirdTitle, checked: false, destructive: true, for: context.window) { answer in
        guard answer.ok else { return }
        let forEveryone = model.clearsHistoryForEveryone || thirdTitle != nil && answer.checked
        let scope = forEveryone ? L.peerHistory.alertsClearHistoryForEveryone : L.peerHistory.alertsClearHistoryForMe
        let details = main.compactDisplayTitle + "\n\n" + scope
        confirmLockdownDestructiveAction(for: context.window, scope: .baseline, title: L.peerInfo.confirmClear, information: details, action: L.peerInfo.confirmClear, useLoomCaption: useLoomCaption) { confirmed in
            if confirmed {
                _ = context.engine.messages.clearHistoryInteractively(peerId: peer.id, threadId: nil, type: forEveryone ? .forEveryone : .forLocalPeer).start()
            }
        }
    }
}
