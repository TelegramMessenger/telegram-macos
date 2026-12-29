import InputDataUI
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

public func clearHistory(context: any AccountContextProtocol, peer: EnginePeer, mainPeer: EnginePeer, canDeleteForAll: Bool? = nil, useLoomCaption: Bool = false) {
    var thridTitle: String? = nil
    var canRemoveGlobally: Bool = canDeleteForAll ?? false
    if case let .user(user) = peer, peer.id != context.account.peerId, user.botInfo == nil, context.limitConfiguration.maxMessageRevokeIntervalInPrivateChats == Int32.max {
        canRemoveGlobally = true
    }
    let clearsHistoryForEveryone = peer._asPeer().clearsHistoryForEveryone
    if canRemoveGlobally, !clearsHistoryForEveryone {
        if case .user = peer {
            thridTitle = L.chat.messageDeleteForMeAndPerson(peer._asPeer().displayTitle)
        } else {
            thridTitle = L.chat.messageDeleteForAll
        }
    }

    let isUserOrSecretChat: Bool
    switch mainPeer {
    case .user, .secretChat:
        isUserOrSecretChat = true
    default:
        isUserOrSecretChat = false
    }
    let isSecretChat: Bool
    if case .secretChat = peer {
        isSecretChat = true
    } else {
        isSecretChat = false
    }

    let information = clearsHistoryForEveryone ? L.peerInfo.confirmClearHistoryChannel(peer._asPeer().displayTitle) : isUserOrSecretChat ? peer.id == context.peerId ? L.peerInfo.confirmClearHistorySavedMesssages : canRemoveGlobally || isSecretChat ? L.peerInfo.confirmClearHistoryUserBothSides : L.peerInfo.confirmClearHistoryUser : L.peerInfo.confirmClearHistoryGroup

    LoomAppUI.ask(information, ok: L.peerInfo.confirmClear, option: thridTitle, checked: false, destructive: true, for: context.window) { answer in
        guard answer.ok else { return }
        let forEveryone = clearsHistoryForEveryone || thridTitle != nil && answer.checked
        let scope = forEveryone ? L.peerHistory.alertsClearHistoryForEveryone : L.peerHistory.alertsClearHistoryForMe
        let details = mainPeer._asPeer().compactDisplayTitle + "\n\n" + scope
        confirmLockdownDestructiveAction(for: context.window, scope: .baseline, title: L.peerInfo.confirmClear, information: details, action: L.peerInfo.confirmClear, useLoomCaption: useLoomCaption) { confirmed in
            if confirmed {
                _ = context.engine.messages.clearHistoryInteractively(peerId: peer.id, threadId: nil, type: forEveryone ? .forEveryone : .forLocalPeer).start()
            }
        }
    }
}
