import ChatModeTypes
import InputDataUI
import LockdownMode
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

public func confirmLockdownChatNavigation(context: any AccountContextProtocol, peerId: EnginePeer.Id, cancelled: @escaping () -> Void = {}, open: @escaping () -> Void) {
    let isOpen = context.bindings.rootNavigation().stack.contains {
        guard let page = $0 as? LoomScreenController, page.account === context, !page.isFinishing else { return false }
        return (page.pageSession as? any ChatPane)?.chatLocation.peerId == peerId
    }
    guard !isOpen else { return open() }
    confirmLockdownChat(context: context, peerId: peerId, scope: .extended, cancelled: cancelled, open: open)
}

public func confirmLockdownChat(context: any AccountContextProtocol, peerId: EnginePeer.Id, scope: LockdownMode.Scope = .baseline, cancelled: @escaping () -> Void = {}, open: @escaping () -> Void) {
    authorizeLockdownChat(context: context, peerId: peerId, scope: scope) { $0 ? open() : cancelled() }
}

public func confirmLockdownChatSignal(context: any AccountContextProtocol, peerId: EnginePeer.Id, scope: LockdownMode.Scope = .baseline) -> Signal<Bool, NoError> {
    lockdownAnswer { authorizeLockdownChat(context: context, peerId: peerId, scope: scope, completion: $0) }
}

func authorizeLockdownChat(context: any AccountContextProtocol, peerId: EnginePeer.Id, scope: LockdownMode.Scope = .baseline, completion: @escaping (Bool) -> Void) {
    let scope: LockdownMode.Scope = peerId.namespace == Namespaces.Peer.SecretChat ? .extended : scope
    guard peerId != context.peerId, LockdownMode.requiresChatAuthorization(scope: scope) else { return completion(true) }
    guard peerId.namespace == Namespaces.Peer.SecretChat || peerId.namespace == Namespaces.Peer.CloudUser else { return completion(true) }
    guard let readPeer = LockdownDialogsHooks.peerAndContact else { return completion(false) }
    _ = (readPeer(context.engine, peerId) |> deliverOnMainQueue).startStandalone(next: { peer, isContact in
        if peerId.namespace == Namespaces.Peer.SecretChat {
            guard case let .secretChat(chat)? = peer else { return completion(false) }
            return authorizeLockdownChat(context: context, peerId: chat.regularPeerId, scope: scope, completion: completion)
        }
        let isBot = peer?._asPeer().isBot == true
        let category: LockdownMode.Category = isBot ? .bots : .nonContactChats
        if isContact && !isBot { return completion(true) }
        let name = peer?._asPeer().displayTitle ?? L.lockdown.chatConfirmationThisPerson
        let title = isBot ? L.lockdown.confirmOpenBotChatTitle : L.lockdown.chatConfirmationOpenNonContactChatTitle
        let information = isBot ? L.lockdown.confirmIsBot(name) : L.lockdown.chatConfirmationNonContactInfo(name)
        let blockedInformation = isBot ? L.lockdown.blockedBots : L.lockdown.blockedNonContactChats
        confirmLockdownCategory(for: context.window, category: category, scope: isBot ? .extended : scope, title: title, information: information, action: L.lockdown.chatConfirmationOpenChat, blockedInformation: blockedInformation, completion: completion)
    })
}
