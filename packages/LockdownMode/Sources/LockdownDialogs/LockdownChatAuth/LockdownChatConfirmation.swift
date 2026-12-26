import ChatModeTypes
import InputDataUI
import LockdownMode
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

public func confirmLockdownChatNavigation(context: any AccountContextProtocol, peerId: PeerId, open: @escaping () -> Void) {
    let isOpen = context.bindings.rootNavigation().stack.contains {
        guard let page = $0 as? LoomScreenController, page.account === context, !page.isFinishing else { return false }
        return (page.pageSession as? any ChatPane)?.chatLocation.peerId == peerId
    }
    guard !isOpen else { return open() }
    confirmLockdownChat(context: context, peerId: peerId, scope: .extended, open: open)
}

public func confirmLockdownChat(context: any AccountContextProtocol, peerId: PeerId, scope: LockdownMode.Scope = .baseline, open: @escaping () -> Void) {
    authorizeLockdownChat(context: context, peerId: peerId, scope: scope) { confirmed in
        if confirmed { open() }
    }
}

public func confirmLockdownChatSignal(context: any AccountContextProtocol, peerId: PeerId, scope: LockdownMode.Scope = .baseline) -> Signal<Bool, NoError> {
    lockdownAnswer { authorizeLockdownChat(context: context, peerId: peerId, scope: scope, completion: $0) }
}

func authorizeLockdownChat(context: any AccountContextProtocol, peerId: PeerId, scope: LockdownMode.Scope = .baseline, completion: @escaping (Bool) -> Void) {
    let scope: LockdownMode.Scope = peerId.namespace == Namespaces.Peer.SecretChat ? .extended : scope
    guard peerId != context.peerId, LockdownMode.requiresChatAuthorization(scope: scope) else {
        completion(true)
        return
    }
    if peerId.namespace == Namespaces.Peer.SecretChat {
        _ = (context.account.postbox.transaction { transaction -> PeerId? in
            (transaction.getPeer(peerId) as? TelegramSecretChat)?.regularPeerId
        } |> deliverOnMainQueue).startStandalone(next: { regularPeerId in
            guard let regularPeerId else {
                completion(false)
                return
            }
            authorizeLockdownChat(context: context, peerId: regularPeerId, scope: scope, completion: completion)
        })
        return
    }
    guard peerId.namespace == Namespaces.Peer.CloudUser else {
        completion(true)
        return
    }

    let peer = TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)
    let contact = TelegramEngine.EngineData.Item.Peer.IsContact(id: peerId)
    _ = (context.engine.data.get(peer, contact) |> deliverOnMainQueue).startStandalone(next: { peer, isContact in
        var isBot = false
        if case let .user(user) = peer, user.botInfo != nil {
            isBot = true
        }
        let category: LockdownMode.Category = isBot ? .bots : .nonContactChats
        if isContact && !isBot {
            completion(true)
            return
        }
        let name = peer?._asPeer().displayTitle ?? L.lockdown.chatConfirmationThisPerson
        let title = isBot ? L.lockdown.confirmOpenBotChatTitle : L.lockdown.chatConfirmationOpenNonContactChatTitle
        let information = isBot ? L.lockdown.confirmIsBot(name) : L.lockdown.chatConfirmationNonContactInfo(name)
        let blockedInformation = isBot ? L.lockdown.blockedBots : L.lockdown.blockedNonContactChats
        confirmLockdownCategory(for: context.window, category: category, scope: isBot ? .extended : scope, title: title, information: information, action: L.lockdown.chatConfirmationOpenChat, blockedInformation: blockedInformation, useLoomCaption: true, completion: completion)
    })
}
