import Cocoa
import Postbox
import TelegramCore
import SwiftSignalKit
import TGUIKit
import Localization
import TelegramTheme
import TelegramContext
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

public func protectedCopyText(_ peer: Peer) -> String {
    if peer.isGroup || peer.isSupergroup {
        return L.copyRestricted.group
    } else if peer is TelegramUser {
        return L.copyRestricted.chat
    } else {
        return L.copyRestricted.channel
    }
}

public func showProtectedCopyAlert(_ message: Message, for window: Window) {
    if let peer = message.peers[message.id.peerId] {
        showModalText(for: window, text: message.paidContent != nil ? L.context.copyPaidMediaRestricted : protectedCopyText(peer))
    }
}

public func showProtectedCopyAlert(_ peer: Peer, for window: Window) {
    showModalText(for: window, text: protectedCopyText(peer))
}

public func showSuccess(window: Window) {
    _ = showModalSuccess(for: window, icon: theme.icons.successModalProgress, delay: 2.0).start()
}
