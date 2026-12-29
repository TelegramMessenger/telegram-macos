import ChatModeTypes
import InputDataUI
import LockdownMode
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

public func confirmLockdownChatNavigation(context: any AccountContextProtocol, peerId: EnginePeer.Id, open: @escaping () -> Void) {
    let isOpen = context.bindings.rootNavigation().stack.contains {
        guard let page = $0 as? LoomScreenController, page.account === context, !page.isFinishing else { return false }
        return (page.pageSession as? any ChatPane)?.chatLocation.peerId == peerId
    }
    guard !isOpen else { return open() }
    confirmLockdownChat(context: context, peerId: peerId, scope: .extended, open: open)
}

public func confirmLockdownChat(context: any AccountContextProtocol, peerId: EnginePeer.Id, scope: LockdownMode.Scope = .baseline, open: @escaping () -> Void) {
    authorizeLockdownChat(context: context, peerId: peerId, scope: scope) { confirmed in
        if confirmed { open() }
    }
}

public func confirmLockdownChatSignal(context: any AccountContextProtocol, peerId: EnginePeer.Id, scope: LockdownMode.Scope = .baseline) -> Signal<Bool, NoError> {
    lockdownAnswer { authorizeLockdownChat(context: context, peerId: peerId, scope: scope, completion: $0) }
}

func authorizeLockdownChat(context: any AccountContextProtocol, peerId: EnginePeer.Id, scope: LockdownMode.Scope = .baseline, completion: @escaping (Bool) -> Void) {
    let scope: LockdownMode.Scope = peerId.namespace == Namespaces.Peer.SecretChat ? .extended : scope
    guard peerId != context.peerId, LockdownMode.requiresChatAuthorization(scope: scope) else {
        completion(true)
        return
    }
    guard peerId.namespace == Namespaces.Peer.SecretChat || peerId.namespace == Namespaces.Peer.CloudUser else { return completion(true) }
    guard let readPeer = LockdownDialogsHooks.peerAndContact else { return completion(false) }
    if peerId.namespace == Namespaces.Peer.SecretChat {
        _ = (readPeer(context.engine, peerId) |> deliverOnMainQueue).startStandalone(next: { peer, _ in
            guard case let .secretChat(chat)? = peer else { return completion(false) }
            authorizeLockdownChat(context: context, peerId: chat.regularPeerId, scope: scope, completion: completion)
        })
        return
    }
    _ = (readPeer(context.engine, peerId) |> deliverOnMainQueue).startStandalone(next: { peer, isContact in
        let isBot = peer?._asPeer().isBot == true
        let category: LockdownMode.Category = isBot ? .bots : .nonContactChats
        if isContact && !isBot {
            completion(true)
            return
        }
        let name = peer?._asPeer().displayTitle ?? L.lockdown.chatConfirmationThisPerson
        let title = isBot ? L.lockdown.confirmOpenBotChatTitle : L.lockdown.chatConfirmationOpenNonContactChatTitle
        let information = isBot ? L.lockdown.confirmIsBot(name) : L.lockdown.chatConfirmationNonContactInfo(name)
        let blockedInformation = isBot ? L.lockdown.blockedBots : L.lockdown.blockedNonContactChats
        confirmLockdownCategory(for: context.window, category: category, scope: isBot ? .extended : scope, title: title, information: information, action: L.lockdown.chatConfirmationOpenChat, blockedInformation: blockedInformation, completion: completion)
    })
}
