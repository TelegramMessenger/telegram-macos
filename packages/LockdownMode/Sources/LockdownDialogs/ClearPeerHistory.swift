import InputDataUI
import Postbox
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

public func clearHistory(context: any AccountContextProtocol, peer: Peer, mainPeer: Peer, canDeleteForAll: Bool? = nil, useLoomCaption: Bool = false) {
    var thridTitle: String? = nil
    var canRemoveGlobally: Bool = canDeleteForAll ?? false
    if peer.id.namespace == Namespaces.Peer.CloudUser && peer.id != context.account.peerId && !peer.isBot, context.limitConfiguration.maxMessageRevokeIntervalInPrivateChats == LimitsConfiguration.timeIntervalForever {
        canRemoveGlobally = true
    }
    let clearsChannel = peer.isChannel && (peer as? TelegramChannel)?.hasPermission(.deleteAllMessages) == true
    if canRemoveGlobally, !clearsChannel {
        thridTitle = (peer as? TelegramUser).map { L.chat.messageDeleteForMeAndPerson($0.displayTitle) } ?? L.chat.messageDeleteForAll
    }

    let information = clearsChannel ? L.peerInfo.confirmClearHistoryChannel(peer.displayTitle) : mainPeer is TelegramUser || mainPeer is TelegramSecretChat ? peer.id == context.peerId ? L.peerInfo.confirmClearHistorySavedMesssages : canRemoveGlobally || peer.id.namespace == Namespaces.Peer.SecretChat ? L.peerInfo.confirmClearHistoryUserBothSides : L.peerInfo.confirmClearHistoryUser : L.peerInfo.confirmClearHistoryGroup

    LoomAppUI.ask(information, ok: L.peerInfo.confirmClear, option: thridTitle, checked: false, destructive: true, for: context.window) { answer in
        guard answer.ok else { return }
        let forEveryone = clearsChannel || thridTitle != nil && answer.checked
        let scope = forEveryone ? L.peerHistory.alertsClearHistoryForEveryone : L.peerHistory.alertsClearHistoryForMe
        let details = mainPeer.compactDisplayTitle + "\n\n" + scope
        confirmLockdownDestructiveAction(for: context.window, scope: .baseline, title: L.peerInfo.confirmClear, information: details, action: L.peerInfo.confirmClear, useLoomCaption: useLoomCaption) { confirmed in
            if confirmed {
                _ = context.engine.messages.clearHistoryInteractively(peerId: peer.id, threadId: nil, type: forEveryone ? .forEveryone : .forLocalPeer).start()
            }
        }
    }
}
