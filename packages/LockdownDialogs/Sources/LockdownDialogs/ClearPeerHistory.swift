import BasicAlerts
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

public func clearHistory(context: any AccountContextProtocol, peer: Peer, mainPeer: Peer, canDeleteForAll: Bool? = nil, useLoomCaption: Bool = false) {
    var thridTitle: String? = nil
    var canRemoveGlobally: Bool = canDeleteForAll ?? false
    if peer.id.namespace == Namespaces.Peer.CloudUser && peer.id != context.account.peerId && !peer.isBot {
        if context.limitConfiguration.maxMessageRevokeIntervalInPrivateChats == LimitsConfiguration.timeIntervalForever {
            canRemoveGlobally = true
        }
    }
    if canRemoveGlobally {
        if let peer = peer as? TelegramUser {
            thridTitle = L.chat.messageDeleteForMeAndPerson(TelegramUtilsHooks.shared.peerTitle(peer))
        } else {
            thridTitle = L.chat.messageDeleteForAll
        }
    }

    let information = mainPeer is TelegramUser || mainPeer is TelegramSecretChat ? peer.id == context.peerId ? L.peerInfo.confirmClearHistorySavedMesssages : canRemoveGlobally || peer.id.namespace == Namespaces.Peer.SecretChat ? L.peerInfo.confirmClearHistoryUserBothSides : L.peerInfo.confirmClearHistoryUser : L.peerInfo.confirmClearHistoryGroup

    verifyAlert(for: context.window, information:information , ok: L.peerInfo.confirmClear, option: thridTitle, optionIsSelected: false, successHandler: { result in
        let scope = result == .thrid ? L.peerHistory.alertsClearHistoryForEveryone : L.peerHistory.alertsClearHistoryForMe
        let details = mainPeer.compactDisplayTitle + "\n\n" + scope
        confirmLockdownDestructiveAction(for: context.window, scope: .baseline, title: L.peerInfo.confirmClear, information: details, action: L.peerInfo.confirmClear, useLoomCaption: useLoomCaption) { confirmed in
            if confirmed {
                _ = context.engine.messages.clearHistoryInteractively(peerId: peer.id, threadId: nil, type: result == .thrid ? .forEveryone : .forLocalPeer).start()
            }
        }
    })
}
