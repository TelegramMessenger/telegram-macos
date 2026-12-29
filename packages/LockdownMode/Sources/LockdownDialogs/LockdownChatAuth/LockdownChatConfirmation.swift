import ChatModeTypes
import InputDataUI
import LockdownMode
import SwiftSignalKit
import TelegramContext
import TelegramCore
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
    guard peerId != context.peerId, LockdownMode.requiresChatAuthorization(scope: .extended) else {
        completion(true)
        return
    }

    let peer = TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)
    let contact = TelegramEngine.EngineData.Item.Peer.IsContact(id: peerId)
    _ = (context.engine.data.get(peer, contact) |> deliverOnMainQueue).startStandalone(next: { peer, isContact in
        if case let .secretChat(secretChat) = peer {
            authorizeLockdownChat(context: context, peerId: secretChat.regularPeerId, scope: .extended, completion: completion)
            return
        }
        guard case let .user(user) = peer, LockdownMode.requiresChatAuthorization(scope: scope) else {
            completion(true)
            return
        }
        let isBot = user.botInfo != nil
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
